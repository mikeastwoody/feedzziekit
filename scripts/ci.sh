#!/usr/bin/env bash
# The package's test command: CI (.github/workflows/ci.yml) calls this script,
# and so can you, so the definition lives in one place.
#
# There is no separate `swift build`: `xcodebuild test` compiles the package.
#
# `swift test` uses SwiftPM's native build system, which copies
# Localizable.xcstrings into the bundle instead of compiling it into
# per-language .lproj tables. xcodebuild compiles the String Catalog the way
# host apps do, so the localization tests see real tables.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

# Scratch for this run, removed at exit: the result bundle and, in CI, the
# temporary keychain. In CI it lives under the job's temp directory.
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/feedzzie-ci.XXXXXX")
keychain_home=
cleanup() {
    local status=$?
    if [ -n "$keychain_home" ] && ! scripts/ci-keychain.sh delete "$keychain_home"; then
        status=1
    fi
    rm -rf "$work"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# In CI only, the Keychain tests get a temporary keychain (see
# scripts/ci-keychain.sh). A local run uses your own session, where the
# Keychain works, and touches no keychain.
if [ "${GITHUB_ACTIONS:-}" = true ]; then
    keychain_home="$work/keychain-home"
    scripts/ci-keychain.sh create "$keychain_home"
    export TEST_RUNNER_HOME="$keychain_home"
fi

xcodebuild test -scheme Feedzzie -destination 'platform=macOS' \
    -resultBundlePath "$work/Tests.xcresult"

# Fails when a test skipped that is not in scripts/allowed-skipped-tests.txt.
scripts/check-skipped-tests.sh "$work/Tests.xcresult"

# iOS is the SDK's main platform, and the macOS run above never compiles the
# `#if os(iOS)` / `#if canImport(UIKit)` branches. Compile for the iOS Simulator
# (no simulator is booted, nothing is run) so an error there fails the gate.
# CI_IOS_DEVELOPER_DIR, when set, names the Xcode for this build: the one for
# the tests may have no iOS Simulator runtime installed, which Xcode 16 needs
# even for a generic destination. A local run uses the selected Xcode.
(
    [ -z "${CI_IOS_DEVELOPER_DIR:-}" ] || export DEVELOPER_DIR="$CI_IOS_DEVELOPER_DIR"
    xcodebuild build -scheme Feedzzie -destination 'generic/platform=iOS Simulator'
)
