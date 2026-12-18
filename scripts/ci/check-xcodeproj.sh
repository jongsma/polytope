#!/bin/bash
# Fail when GroovyBox.xcodeproj is not what xcodegen generates from project.yml:
# the generated project differs from the committed one, or gains a file that
# git does not track.
#
# Usage: scripts/ci/check-xcodeproj.sh [path-to-xcodegen]   (default: xcodegen)
set -euo pipefail

xcodegen_bin="${1:-xcodegen}"
project="GroovyBox.xcodeproj"

"$xcodegen_bin" generate

status=$(git status --porcelain --untracked-files=all -- "$project")
if [[ -n "$status" ]]; then
    echo "check-xcodeproj: $project is out of date; run 'xcodegen generate' and commit the result."
    echo "$status"
    git diff -- "$project"
    exit 1
fi
echo "check-xcodeproj: $project matches project.yml"
