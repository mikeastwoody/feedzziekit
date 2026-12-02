# QuickStart

A minimal iOS app that adds Feedzzie by following the
[integration guide](../../docs/integration/ios.md), step by step: a Settings
screen whose "Suggestions" row pushes the board, with the number of unread
notifications on it, and the same board in a sheet.

| Guide step | In this app |
|---|---|
| [1. Requirements](../../docs/integration/ios.md#1-requirements) | iOS 16 deployment target, Swift 6 language mode. |
| [2. Install the package](../../docs/integration/ios.md#2-install-the-package) | `QuickStart.xcodeproj`: the package, Up to Next Minor Version from 0.4.1, and its product **Feedzzie** in the QuickStart target. |
| [3](../../docs/integration/ios.md#3-get-your-boards-public-key)–[4. Configure at app start](../../docs/integration/ios.md#4-configure-at-app-start) | [`QuickStart/QuickStartApp.swift`](QuickStart/QuickStartApp.swift): `Feedzzie.configure` and `supportEmail` in the `App`'s `init`. |
| [5. Show the board](../../docs/integration/ios.md#5-show-the-board), [6. Notifications](../../docs/integration/ios.md#6-notifications) | [`QuickStart/ContentView.swift`](QuickStart/ContentView.swift): the pushed board with `.badge` and `.task`, the sheet with `onDismiss`. |
| [7. Appearance](../../docs/integration/ios.md#7-appearance) | `QuickStartApp.swift`: a teal and mint accent, rounded type. |
| [8. Languages](../../docs/integration/ios.md#8-languages) | [`QuickStart/Info.plist`](QuickStart/Info.plist): `CFBundleLocalizations` with the board's twelve languages. |
| [9. Privacy](../../docs/integration/ios.md#9-privacy) | Nothing in code: the package brings its privacy manifest. |

The project references the package at
`https://github.com/mikeastwoody/feedzziekit`, this repository, Up to Next
Minor Version from 0.4.1. An app adds it from the URL in the guide's step 2.

## Run it

1. Open `QuickStart.xcodeproj` in Xcode 16 or later.
2. Choose an iOS Simulator or your device (with your team under Signing &
   Capabilities) and run.

The app shows the board "QuickStart test" on feedzzie.com, a board for
trying the SDK that reviews every idea before it is public: an idea you send
shows to you as "In review" and never appears to anyone else unless the team
approves it. Its key expires on 2027-02-24; after that the board says it
cannot load until a new key replaces it. To see your own board, put its
public key in `QuickStartApp.swift` instead.

## UI tests

`QuickStartUITests` walks the app with no Feedzzie server: the pushed board
and its new-idea form, the badge and the bell counting an idea that moved
forward, its "Notifications", the board in a sheet, and the board in
Spanish. The app then answers every request from the stub of the
[Example](../../Example) app, `Example/FeedzzieExample/DemoMock.swift`,
which this target compiles in Debug only, with
[`QuickStart/TestHooks.swift`](QuickStart/TestHooks.swift); a Release build
leaves both out. Neither is part of an integration.

`QuickStartLiveUITests` runs the app against the real "QuickStart test"
board: the board loads, a sent idea waits for review, "My ideas" and
"Notifications" open, and a vote reaches the server when the board has a
public idea. It writes to that board, so it runs only with
`TEST_RUNNER_QUICKSTART_LIVE=1` in xcodebuild's environment and is skipped
otherwise; its ideas are titled "[Test] QuickStart guide check".

```sh
xcodebuild test -project Examples/QuickStart/QuickStart.xcodeproj -scheme QuickStart \
    -destination 'platform=iOS Simulator,name=<simulator>' CODE_SIGNING_ALLOWED=NO
```

With `TEST_RUNNER_QUICKSTART_SCREENSHOT_DIR=<dir>` in xcodebuild's
environment, the tests also save their screenshots there. CI does not run
these tests yet.
