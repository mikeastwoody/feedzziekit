#!/usr/bin/env bash
# Fails when a test skipped that is not on the allow-list. Called by
# scripts/ci.sh after `xcodebuild test`, so CI and local runs both run it,
# and by scripts/ci-ios.sh on each iOS result bundle, with the iOS allow-list.
#
#   scripts/check-skipped-tests.sh <result bundle> [allow-list]
#
# A green run that skips tests nobody reads is a false green: a runner whose
# Keychain is unusable skips every Keychain test and still reports a green
# total. Every skip must be expected, with its reason in
# scripts/allowed-skipped-tests.txt.
set -euo pipefail

if [ $# -lt 1 ] || [ $# -gt 2 ]; then
    echo "usage: $0 <result bundle> [allow-list]" >&2
    exit 64
fi
bundle=$1
allowlist=${2:-"$(dirname "${BASH_SOURCE[0]}")/allowed-skipped-tests.txt"}

# The allow-list: one test per line, `Suite/test()  # reason`. Blank lines and
# lines starting with `#` are comments. An entry without a reason is an error.
allowed=()
while IFS= read -r line || [ -n "$line" ]; do
    trimmed=$(printf '%s' "$line" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
    case "$trimmed" in
    '' | '#'*) continue ;;
    esac
    id=$(printf '%s' "$trimmed" | sed -E 's/[[:space:]]*#.*$//')
    reason=$(printf '%s' "$trimmed" | sed -nE 's/^[^#]*#[[:space:]]*//p')
    if [ -z "$reason" ]; then
        echo "error: $allowlist: '$id' has no reason (write it after '#')" >&2
        exit 1
    fi
    allowed+=("$id")
done < "$allowlist"

xcrun xcresulttool get test-results summary --path "$bundle" --compact |
    jq -r '"Tests: \(.totalTestCount) total, \(.passedTests) passed, \(.failedTests) failed, \(.skippedTests) skipped, \(.expectedFailures) expected failures (\(.result))"'

# Each skipped test once, as `Suite/test()<TAB>reason`.
skipped=$(xcrun xcresulttool get test-results tests --path "$bundle" --compact |
    jq -r '.. | objects
        | select(.nodeType? == "Test Case" and .result? == "Skipped")
        | [.nodeIdentifier,
           ([.children[]? | select(.nodeType == "Skip Message") | .name][0] // ""
            | sub("^Test skipped - "; ""))]
        | @tsv' |
    sort -u)

not_allowed=0
if [ -n "$skipped" ]; then
    echo "Skipped tests:"
    while IFS=$'\t' read -r id reason; do
        verdict="NOT ALLOWED"
        for entry in ${allowed[@]+"${allowed[@]}"}; do
            if [ "$entry" = "$id" ]; then
                verdict="allowed"
                break
            fi
        done
        [ "$verdict" = allowed ] || not_allowed=$((not_allowed + 1))
        printf '  %-11s  %s  (%s)\n' "$verdict" "$id" "$reason"
    done <<< "$skipped"
fi

if [ "$not_allowed" -gt 0 ]; then
    echo "error: $not_allowed skipped test(s) not on the allow-list ($allowlist)." >&2
    echo "Make the test run, or add it there with the reason it may skip." >&2
    exit 1
fi
echo "Skip check passed: every skipped test is on the allow-list."
