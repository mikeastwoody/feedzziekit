#!/usr/bin/env bash
# The iOS tests: the package's tests and a subset of the Example app's UI
# tests, run on an iOS Simulator of their own. Every release is tested this
# way before it is published. Pull requests run scripts/ci.sh, which tests on
# macOS and only compiles for the iOS Simulator.
#
#   scripts/ci-ios.sh
#
# The load rules, which this script follows:
#   - It takes no lock of its own: on a machine shared with other builds, the
#     caller serializes it with them (in CI, the job does).
#   - A simulator starts only while the one-minute load average
#     (`sysctl -n vm.loadavg`) is under 20. The script waits up to 20 minutes
#     for it to drop, then fails without starting one.
#   - The simulator is its own: an iPhone 18 Pro created on the newest iOS
#     runtime installed, erased before the run and deleted at exit, also when a
#     test fails or the run is cancelled. Parallel testing is off, so Xcode
#     clones no other simulator.
#   - One run of each suite, no retries.
#
# The UI tests are a subset (UI_TESTS below): the offline and reload suites
# without their screenshot tests, and a smoke test of the board. The whole UI
# suite takes about 110 minutes; run it by hand before a release that changes
# the UI:
#   xcodebuild test -project Example/FeedzzieExample.xcodeproj \
#       -scheme FeedzzieExample -destination 'id=<simulator>'
#
# Both suites always run, so one run reports both; the script fails when either
# failed. Each result bundle then goes through scripts/check-skipped-tests.sh
# with the iOS allow-list, scripts/allowed-skipped-tests-ios.txt.
#
# Env:
#   FZ_IOS_SIMULATOR_NAME  name of the simulator (default feedzzie-ci-ios-<pid>).
#                          CI passes one with the run's id, so a later step can
#                          check that it is gone.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

DEVICE_TYPE="iPhone 18 Pro"
MAX_LOAD=20
LOAD_WAIT_SECONDS=1200
LOAD_POLL_SECONDS=30
ALLOWLIST=scripts/allowed-skipped-tests-ios.txt
# The UI subset, about 8 minutes: every test of the offline and reload suites
# but their screenshot tests (several minutes each), and the board's smoke
# tests: pushed and closed, a board that cannot load, the detail's vote and
# menu, the new-idea sheet, and submit, block and report.
# FeedzzieDemoVideoUITests is left out on purpose: it records the demo video,
# with pauses, and skips without FZ_RECORD_DEMO_VIDEO=1.
UI_TESTS=(
    FeedzzieOfflineUITests/testWithNoNetworkTheBoardShowsItsCopyAndKeepsAVoteAndAnIdea
    FeedzzieOfflineUITests/testWithASlowServerTheBoardWaitsThenShowsItsCopy
    FeedzzieOfflineUITests/testWithNoCopyAtTheLargestSizeTryAgainEndsAboveThePlus
    FeedzzieReloadUITests
    FeedzzieBoardUITests/testTheBoardIsPushedFromTheHostAndClosesWithBack
    FeedzzieBoardUITests/testABoardThatCannotLoadSaysWhyWithTryAgain
    FeedzzieBoardUITests/testTheDetailVotesAndOffersItsActionsInTheMenu
    FeedzzieBoardUITests/testTheBoardComesBackWholeAfterTheNewIdeaSheet
    FeedzzieBoardUITests/testSubmitBlockAndReportStillWork
)

name=${FZ_IOS_SIMULATOR_NAME:-feedzzie-ci-ios-$$}

# In CI the message also shows as an annotation on the run.
error() {
    if [ "${GITHUB_ACTIONS:-}" = true ]; then
        echo "::error title=Test iOS::$1"
    fi
    echo "error: $1" >&2
}

# Scratch for this run, removed at exit: the result bundles.
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/feedzzie-ci-ios.XXXXXX")
udid=
cleanup() {
    local status=$?
    if [ -n "$udid" ]; then
        xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
        if xcrun simctl delete "$udid"; then
            echo "Deleted the simulator $name ($udid)"
        else
            error "could not delete the simulator $name ($udid): delete it with xcrun simctl delete $udid"
            status=1
        fi
    fi
    rm -rf "$work"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# 1. Wait for the load to drop. `vm.loadavg` prints "{ 1m 5m 15m }".
started=$(date +%s)
while :; do
    load=$(sysctl -n vm.loadavg | awk '{ print $2 }')
    if awk -v load="$load" -v max="$MAX_LOAD" 'BEGIN { exit !(load < max) }'; then
        echo "Load average $load is under $MAX_LOAD"
        break
    fi
    waited=$(($(date +%s) - started))
    if [ "$waited" -ge "$LOAD_WAIT_SECONDS" ]; then
        error "the one-minute load average was still $load (limit $MAX_LOAD) after ${LOAD_WAIT_SECONDS}s, so no simulator was started. Run it again when the machine is quieter."
        exit 1
    fi
    echo "Load average $load is not under $MAX_LOAD; waited ${waited}s of ${LOAD_WAIT_SECONDS}s"
    sleep "$LOAD_POLL_SECONDS"
done

# 2. The newest iOS runtime installed, and the device type on it.
runtime=$(xcrun simctl list runtimes --json | jq -r '
    [.runtimes[] | select(.platform == "iOS" and .isAvailable)]
    | sort_by(.version | split(".") | map(tonumber))
    | last // {} | .identifier // empty')
if [ -z "$runtime" ]; then
    error "no iOS Simulator runtime is installed (xcrun simctl list runtimes)"
    exit 1
fi
device_type=$(xcrun simctl list runtimes --json | jq -r --arg runtime "$runtime" --arg name "$DEVICE_TYPE" '
    .runtimes[] | select(.identifier == $runtime)
    | .supportedDeviceTypes[] | select(.name == $name) | .identifier')
if [ -z "$device_type" ]; then
    error "the runtime $runtime has no $DEVICE_TYPE (xcrun simctl list runtimes --json)"
    exit 1
fi

# 3. The simulator of this run.
udid=$(xcrun simctl create "$name" "$device_type" "$runtime")
echo "Created the simulator $name ($udid): $DEVICE_TYPE on $runtime"
xcrun simctl erase "$udid"

# Both suites on that simulator only, without parallel clones or the
# diagnostics collection that slows a failing run.
test_flags=(-destination "id=$udid" -parallel-testing-enabled NO -collect-test-diagnostics never)
failed=()

# 4. The package's tests: the UIKit paths of the contrast engine, the palette
# and the tests behind `#if canImport(UIKit)` / `#if os(iOS)`.
if ! xcodebuild test -scheme Feedzzie "${test_flags[@]}" \
    -resultBundlePath "$work/Package-iOS.xcresult"; then
    failed+=("package tests")
fi
if [ -d "$work/Package-iOS.xcresult" ]; then
    scripts/check-skipped-tests.sh "$work/Package-iOS.xcresult" "$ALLOWLIST" ||
        failed+=("package skip check")
else
    failed+=("package tests (no result bundle)")
fi

# 5. The Example app's UI tests, the subset above. Example/ is an XcodeGen
# project; the .xcodeproj is not in git.
only_testing=()
for test in "${UI_TESTS[@]}"; do
    only_testing+=("-only-testing:FeedzzieExampleUITests/$test")
done
if ! xcodegen generate --spec Example/project.yml --quiet; then
    failed+=("xcodegen generate")
else
    if ! xcodebuild test -project Example/FeedzzieExample.xcodeproj -scheme FeedzzieExample \
        "${test_flags[@]}" "${only_testing[@]}" -resultBundlePath "$work/UITests-iOS.xcresult"; then
        failed+=("UI tests")
    fi
    if [ -d "$work/UITests-iOS.xcresult" ]; then
        scripts/check-skipped-tests.sh "$work/UITests-iOS.xcresult" "$ALLOWLIST" ||
            failed+=("UI skip check")
    else
        failed+=("UI tests (no result bundle)")
    fi
fi

if [ "${#failed[@]}" -gt 0 ]; then
    joined=$(printf '%s, ' "${failed[@]}")
    error "failed on iOS: ${joined%, }"
    exit 1
fi
echo "iOS tests passed: package tests and the UI subset on $DEVICE_TYPE ($runtime)"
