#!/usr/bin/env bash
# A throwaway keychain for the Keychain tests in CI. Called by scripts/ci.sh,
# only when GITHUB_ACTIONS=true; a local run never touches a keychain.
#
#   scripts/ci-keychain.sh create <home>
#   scripts/ci-keychain.sh delete <home>
#
# Why: a self-hosted runner that runs as a user account but in its own
# security session (its LaunchAgent sets SessionCreate) finds that account's
# login keychain locked, and it cannot prompt, so every SecItem call fails
# with errSecInteractionNotAllowed (-25308) and the tests that need the
# Keychain skip. That same isolation keeps job code away from the account's
# credentials, so the fix is not to reach that keychain.
#
# Where: only in a security session that cannot show a Keychain dialog. In a
# login session, a process whose code signature differs from the one that
# saved an item, such as an executable rebuilt since, asks on screen for this
# keychain's password, which is random and known to no one, and the dialog
# waits there until someone dismisses it. So `create` refuses unless it runs
# in CI, in a session without graphic access. A GitHub-hosted runner is a
# throwaway VM that nobody watches, so its session is not checked. It is
# recognised by RUNNER_ENVIRONMENT=github-hosted together with the account the
# job runs as: `runner` on GitHub's macOS images (/Users/runner in
# actions/runner-images). Any process can set the variables, but not its
# account, so in a person's own session the check still runs. `delete` runs
# anywhere, so cleanup always can.
#
# How: `security` and the test runner keep their keychain search list and
# default keychain in the user preference domain, read from
# $HOME/Library/Preferences/com.apple.security.plist. Every `security` call
# below runs with HOME=<home>, a fresh directory under the job's temp
# directory, so the search list, the default keychain and the keychain file all
# live there, and the account's own preferences are never written.
# scripts/ci.sh passes the same HOME to the test runner (TEST_RUNNER_HOME), so
# the tests' SecItem calls land in this keychain. `create` and `delete` both
# check that the account's own search list and default keychain are unchanged.
set -euo pipefail

usage() {
    echo "usage: $0 create|delete <home>" >&2
    exit 64
}

[ $# -eq 2 ] || usage
action=$1
home=$2
# An absolute path to a directory of its own: `delete` removes it.
case "$home" in
/*/*) ;;
*) usage ;;
esac
keychain="$home/Library/Keychains/feedzzie-ci.keychain-db"
snapshot="$home/owner-keychain-preferences.txt"

# The account's own user-domain search list and default keychain, read with
# its real HOME. Read-only.
owner_preferences() {
    security list-keychains -d user
    security default-keychain -d user
}

# Fails when the account's own preferences differ from the snapshot taken by
# `create`.
check_owner_preferences() {
    if ! owner_preferences | diff -u "$snapshot" - >&2; then
        echo "error: the account's own keychain search list or default keychain changed" >&2
        exit 1
    fi
    echo "The account's own keychain search list and default keychain are unchanged:"
    sed 's/^/  /' "$snapshot"
}

# Exits unless this is a CI job whose security session cannot show a Keychain
# dialog (see "Where" above).
check_session() {
    if [ "${GITHUB_ACTIONS:-}" != true ]; then
        echo "error: $0 create runs only in CI (GITHUB_ACTIONS=true): a keychain made in a login session can ask for its password on screen. Run Keychain code through the tests (scripts/ci.sh)." >&2
        exit 1
    fi
    if [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ] && [ "$(id -un)" = runner ]; then
        echo "GitHub-hosted runner (account runner): its security session is not checked." >&2
        return
    fi
    # SessionGetInfo for this process's own session; it opens no keychain.
    # securityd shows Keychain dialogs only to a session with
    # sessionHasGraphicAccess (0x10, Security/AuthSession.h).
    local info session attributes
    info=$(/usr/bin/python3 -I -c '
import ctypes
sec = ctypes.CDLL("/System/Library/Frameworks/Security.framework/Security")
session, attributes = ctypes.c_uint32(), ctypes.c_uint32()
# 0xFFFFFFFF is callerSecuritySession.
status = sec.SessionGetInfo(ctypes.c_uint32(0xFFFFFFFF), ctypes.byref(session), ctypes.byref(attributes))
if status:
    raise SystemExit(f"error: SessionGetInfo failed with {status}")
print(session.value, attributes.value)
')
    read -r session attributes <<< "$info"
    if (( attributes & 0x10 )); then
        printf 'error: security session %s (attributes %#x) has graphic access, so a Keychain dialog would reach the screen. The runner must run in its own session: SessionCreate in its LaunchAgent.\n' "$session" "$attributes" >&2
        exit 1
    fi
    printf 'Security session %s (attributes %#x) has no graphic access: no Keychain dialog can reach a screen.\n' "$session" "$attributes" >&2
}

case "$action" in
create)
    check_session
    [ ! -e "$home" ] || { echo "error: $home already exists" >&2; exit 1; }
    mkdir -p "$home/Library/Keychains" "$home/Library/Preferences"
    owner_preferences > "$snapshot"

    # A random password: the keychain holds only the tests' items and is
    # deleted at the end of the run.
    password=$(uuidgen)
    HOME=$home security create-keychain -p "$password" "$keychain"
    # No lock timeout and no lock on sleep, so a slow run cannot lock it.
    HOME=$home security set-keychain-settings "$keychain"
    HOME=$home security unlock-keychain -p "$password" "$keychain"
    HOME=$home security list-keychains -d user -s "$keychain"
    HOME=$home security default-keychain -d user -s "$keychain"

    {
        echo "Temporary keychain for the tests: $keychain"
        echo "Its search list and default keychain (HOME=$home):"
        HOME=$home security list-keychains -d user | sed 's/^/  /'
        HOME=$home security default-keychain -d user | sed 's/^/  /'
        check_owner_preferences
    } >&2
    ;;
delete)
    if [ -e "$keychain" ]; then
        HOME=$home security delete-keychain "$keychain"
        echo "Deleted the temporary keychain $keychain" >&2
    fi
    if [ -f "$snapshot" ]; then
        check_owner_preferences >&2
    fi
    rm -rf "$home"
    ;;
*)
    usage
    ;;
esac
