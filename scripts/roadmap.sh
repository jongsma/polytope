#!/bin/bash
# Writes ROADMAP.md: a carbon copy of the open GitHub issues, grouped by
# milestone in version order, so the roadmap can also be read on Codeberg
# and offline. Run it after the issues change; commit ROADMAP.md with the
# normal push.
#
#   scripts/roadmap.sh            # reads the issues with gh, writes ROADMAP.md
#
# Only issues opened by a maintainer are copied: anyone can open an issue and
# edit it later, and outside text must not land in the repo. An accepted
# outside report gets an issue of its own by a maintainer, linking to it.
#
# If GitHub cannot be reached, the script fails and leaves ROADMAP.md as it
# is. The same issues always give the same file (no date in it).
#
# For tests: ROADMAP_INPUT=<file> reads the issue list (the JSON of
# `gh issue list --json number,title,url,author,milestone,labels,body`) from
# a file instead of GitHub, and ROADMAP_OUTPUT=<file> writes elsewhere.
set -euo pipefail

MAINTAINERS='["jongsma"]'
REPO="jongsma/polytope"

cd "$(dirname "$0")/.."
out="${ROADMAP_OUTPUT:-ROADMAP.md}"

if [[ -n "${ROADMAP_INPUT:-}" ]]; then
  issues="$(cat "$ROADMAP_INPUT")"
else
  issues="$(gh issue list --repo "$REPO" --state open --limit 1000 \
    --json number,title,url,author,milestone,labels,body)"
fi

tmp="$(mktemp "${out}.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

jq -r --argjson maintainers "$MAINTAINERS" '
  # Shift the headings of an issue body two levels down, outside code fences.
  def demote:
    gsub("\r"; "")
    | reduce (split("\n")[]) as $l ({fence: false, out: []};
        if ($l | test("^\\s*(```|~~~)")) then .fence = (.fence | not) | .out += [$l]
        elif (.fence | not) and ($l | test("^#{1,4} ")) then .out += ["##" + $l]
        else .out += [$l] end)
    | .out | join("\n");
  # Version order: v0.9 < v0.10 < v1.0 < v1.x; no milestone last.
  def key: if . == null then [1e9] else ltrimstr("v") | split(".") | map(tonumber? // 1e8) end;
  [ .[] | select(.author.login as $a | $maintainers | index($a)) ]
  | group_by(.milestone.title // null)
  | sort_by(.[0].milestone.title // null | key)
  | "# Roadmap\n\n> This file is a carbon copy of the GitHub issues, kept so the roadmap can also be read on Codeberg. Don'"'"'t edit it: change the issue, then run `scripts/roadmap.sh`.\n\nThe issues: https://github.com/jongsma/polytope/issues\n"
    + (map(
        "\n## " + (.[0].milestone.title // "No milestone") + "\n"
        + (sort_by(.number) | map(
            "\n### #\(.number) \(.title)\n\n\(.url)"
            + (if (.labels | length) > 0 then " · " + (.labels | map(.name) | sort | join(", ")) else "" end)
            + "\n\n" + ((.body // "") | demote | sub("\\s+$"; "")) + "\n"
          ) | join(""))
      ) | join(""))
' <<<"$issues" >"$tmp"

mv "$tmp" "$out"
trap - EXIT
