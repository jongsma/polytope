#!/bin/bash
# Fail when a line added between the merge base of <base-revision> and HEAD
# holds an emoji (the pattern of groovy-verify step 5). Removed lines, file
# names and diff headers do not count.
#
# Usage: scripts/ci/check-emojis.sh <base-revision>
#
# An empty, all-zero or unknown <base-revision> (a new branch, a force push)
# compares with HEAD~1 instead and says so.
set -euo pipefail

base="${1:-}"
fallback=0

if [[ -z "$base" || "$base" =~ ^0+$ ]]; then
    fallback=1
elif ! git rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
    fallback=1
fi

if [[ $fallback -eq 1 ]]; then
    echo "check-emojis: base '${base}' is empty, all zeros or not in this clone; comparing with HEAD~1"
    base="HEAD~1"
    if ! git rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
        echo "check-emojis: HEAD has no parent; comparing with the empty tree"
        base=$(git hash-object -t tree /dev/null)
    fi
fi

if merge_base=$(git merge-base "$base" HEAD 2>/dev/null); then
    :
else
    # The empty tree, or histories without a common commit: compare directly.
    merge_base="$base"
fi

echo "check-emojis: scanning added lines in $merge_base..HEAD"

# One pass: only '+' lines inside hunks (after an '@@' line, before the next
# 'diff --git' line), so the '+++' file headers are never read as content.
found=$(git diff --no-color --no-ext-diff --no-textconv "$merge_base" HEAD | perl -CSD -ne '
    if (/^diff --git /) { $in = 0; next }
    if (/^\@\@ /)       { $in = 1; next }
    print if $in && /^\+/ && /\p{Extended_Pictographic}/;
')

if [[ -n "$found" ]]; then
    echo "check-emojis: emoji found on these added lines (no emojis anywhere):"
    echo "$found"
    exit 1
fi
echo "check-emojis: no emoji on added lines"
