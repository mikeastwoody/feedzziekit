# Contributing to FeedzzieKit

Thanks for helping improve FeedzzieKit.

## Issues

Issues are welcome. Open one with a form:

- **Bug report**, for something that does not work as the README describes.
- **Idea**, for a new feature or a change. Ideas are collected on the public
  board, <https://feedzzie.com/mikeastwood/feedzzie>, where others can vote on
  them, so you can also post yours there.

Search the open and closed issues first. If yours is already there, add what is
new to it instead of opening another.

## Security problems

Never report a security problem in an issue, a pull request or a discussion.
Report it privately, as [SECURITY.md](SECURITY.md) explains.

## Pull requests

FeedzzieKit is developed in a private repository, and each version is published
here as a copy of it. A pull request here is never merged as it is: it is read
as a proposal. If it is accepted, the change lands in the next version,
credited to you.

When a proposal is accepted, the commit that brings it into a version names you
as a co-author with a `Co-authored-by` trailer, and that version's CHANGELOG
entry names your GitHub username.

By contributing, you agree that your contribution is licensed under the
project's MIT license.

Before you open a pull request:

1. Link it to an issue: open one for the change, or find the one it addresses.
2. Keep it to one change. Unrelated fixes go in pull requests of their own.
3. Add or update tests for the behavior you change.
4. Run `scripts/ci.sh` and make sure it passes.

### Running `scripts/ci.sh`

The script needs a Mac with Xcode 16 or later, `jq` (included with macOS 15
and later) and Xcode's iOS Simulator platform installed (Xcode → Settings →
Components). Run it from the repository's root, in a logged-in macOS session,
since the Keychain tests use that session's Keychain:

```sh
scripts/ci.sh
```

It does three things, and fails if any of them fails:

1. It runs the package's tests on macOS.
2. It checks that no test was skipped other than those listed, with their
   reasons, in `scripts/allowed-skipped-tests.txt`.
3. It compiles the package for the iOS Simulator, so that iOS-only code is
   checked too. Nothing is launched.

If your change touches the views or other iOS-only code, you can also run
`scripts/ci-ios.sh`, which runs the tests on an iOS Simulator; the README's
Development section says what it needs.
