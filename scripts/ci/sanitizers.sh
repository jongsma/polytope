#!/usr/bin/env bash
# Runs the test suite under clang sanitizers. Used by .github/workflows/sanitizers.yml
# and runnable locally from the repository root.
#
#   scripts/ci/sanitizers.sh address [scratch-path]   address + undefined behaviour, whole suite
#   scripts/ci/sanitizers.sh thread  [scratch-path]   thread sanitizer, hand-off and stress suites
#
# The default scratch path is .build-sanitizer-<mode> (ignored by git). Exit status is
# non-zero on a failed test or a sanitizer finding, and when a suite or skip name below
# matches no test (a renamed test must not drop out of the run silently).
# See docs/testing.md "CI".
set -euo pipefail

mode="${1:-}"
scratch="${2:-.build-sanitizer-$mode}"

# Fails, naming every pattern in the arguments that matches no line of the test list.
check_names() {
  local listing="$1" bad=0 name
  shift
  for name in "$@"; do
    if ! grep -Eq -- "$name" "$listing"; then
      echo "sanitizers.sh: '$name' matches no test (renamed or removed?); fix the list in scripts/ci/sanitizers.sh" >&2
      bad=1
    fi
  done
  return $bad
}

case "$mode" in
  address)
    # R-1: positive controls of the malloc counter. The counter is blind under the
    # address sanitizer, so these must fail there; the other counting tests keep running.
    # R-2: the hashes move because instrumentation stops clang fusing sin and cos into
    # __sincosf_stret (an ulp apart in some arguments). Not a finding.
    # R-3: time-bound; too slow on a small runner under instrumentation. ci.yml runs it.
    skip_names=(
      AudioThreadSafetyTests/mallocCounterSeesSwiftAndC
      MasterFixtureTests/compressorCreateDestroyBalanced
      MasterFixtureTests/limiterCreateDestroyBalanced
      MasterFixtureTests/tapeCreateDestroyBalanced
      MasterFixtureTests/transformerCreateDestroyBalanced
      MasterFixtureTests/valveCreateDestroyBalanced
      MasterFixtureTests/consoleCreateDestroyBalanced
      StreamedIdentityGuardTests/guardCase
      BackgroundExportTests/mainActorRunsDuringRender
    )
    skips=()
    for name in "${skip_names[@]}"; do skips+=(--skip "$name"); done
    flags=(--scratch-path "$scratch" --sanitize=address
           -Xcxx -fsanitize=undefined -Xcxx -fno-sanitize-recover=undefined)
    # Same flags and scratch path as the run, so the listing does not cause a second build.
    listing="$(mktemp)"
    swift test list "${flags[@]}" > "$listing"
    check_names "$listing" "${skip_names[@]}" || { rm -f "$listing"; exit 1; }
    rm -f "$listing"
    exec swift test "${flags[@]}" "${skips[@]}"
    ;;
  thread)
    # The hand-off and stress suites. Each name must match a test.
    suites=(
      ConcurrentEditStressTests
      TypedParamsStressTests
      TripleBufferTests
      AudioThreadSafetyTests
      HandoffIdentityTests
      LiveRecorderTests
    )
    # mallocCounterSeesSwiftAndC: the malloc counter's positive control (blind here).
    skip_names=(AudioThreadSafetyTests/mallocCounterSeesSwiftAndC)
    filter="$(IFS='|'; echo "${suites[*]}")"
    flags=(--scratch-path "$scratch" --sanitize=thread)
    listing="$(mktemp)"
    swift test list "${flags[@]}" > "$listing"
    check_names "$listing" "${suites[@]}" "${skip_names[@]}" || { rm -f "$listing"; exit 1; }
    rm -f "$listing"
    export GROOVY_TSAN=1
    export TSAN_OPTIONS=halt_on_error=1
    exec swift test "${flags[@]}" --filter "$filter" --skip "${skip_names[0]}"
    ;;
  *)
    echo "usage: $0 address|thread [scratch-path]" >&2
    exit 2
    ;;
esac
