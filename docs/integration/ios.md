# Integrate Feedzzie in an iOS app

This guide adds Feedzzie's feedback board to an iOS app, in the order you do
it: install the package, configure it with your board's key, show the board,
then make it yours. Each step links to the [README](../../README.md), the
reference for every detail.

[`Examples/QuickStart`](../../Examples/QuickStart) is a minimal app that
follows these steps, with a table of where each one is.

1. [Requirements](#1-requirements)
2. [Install the package](#2-install-the-package)
3. [Get your board's public key](#3-get-your-boards-public-key)
4. [Configure at app start](#4-configure-at-app-start)
5. [Show the board](#5-show-the-board)
6. [Notifications](#6-notifications)
7. [Appearance](#7-appearance)
8. [Languages](#8-languages)
9. [Privacy](#9-privacy)
10. [Troubleshooting](#10-troubleshooting)

---

## 1. Requirements

- **iOS 16** or later. (The package also runs on macOS 13; this guide covers
  iOS.)
- **Xcode 16** or later. The package declares `swift-tools-version:6.0`,
  the Swift that Xcode 16 ships.
- **Nothing else to install.** The package has no dependencies of its own.

Everything on `Feedzzie` is `@MainActor`: call it from your app's main actor,
as SwiftUI's `App`, a `View` and a UIKit app delegate already are.

## 2. Install the package

### With Xcode

1. Open your app's project and choose **File → Add Package Dependencies…**
2. Paste the package's URL in the search field:

   ```
   https://github.com/mikeastwoody/feedzziekit
   ```

3. Set **Dependency Rule** to **Up to Next Minor Version** from **0.4.1**
   (see [Choosing and moving versions](#choosing-and-moving-versions)), and
   click **Add Package**.
4. In the list of products, choose your app's target for **Feedzzie** and
   click **Add Package**.

### In a `Package.swift`

When the code that shows the board lives in a package of your own (a
feature module your app depends on), add Feedzzie to that package:

```swift
// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Settings",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "Settings", targets: ["Settings"]),
    ],
    dependencies: [
        .package(url: "https://github.com/mikeastwoody/feedzziekit", .upToNextMinor(from: "0.4.1")),
    ],
    targets: [
        .target(
            name: "Settings",
            dependencies: [
                .product(name: "Feedzzie", package: "feedzziekit"),
            ]
        ),
    ]
)
```

- `platforms` must say iOS 16 or later: Feedzzie supports no earlier iOS, and
  SwiftPM refuses a package whose platforms are lower than those of a
  library it uses.
- `package:` is the last part of the URL, `feedzziekit`, not the name the
  package gives itself.

Then `import Feedzzie` wherever you use it.

## 3. Get your board's public key

In Feedzzie, open **Settings → API Keys** and create a **public** key in the
project whose board your app shows. It starts with `fz_pub_` and identifies
that project. Copy it when Feedzzie shows it: it is shown only once.

A key stops working when it expires (new keys last 90 days by default) or is
revoked, and the board then cannot load in every installed copy of your app
that carries it. Check its expiry date, and ship a new key in an update before
it.

A public key is safe to embed in your app: it can only reach the project's
board (`/api/widget/*`). **Never embed a secret `fz_live_` key.**
`Feedzzie.configure` refuses any key that does not start with `fz_pub_`, with
`Feedzzie.ConfigurationError.invalidKeyPrefix`.

## 4. Configure at app start

Call `configure` once, as your app starts and before any Feedzzie view shows.
In a SwiftUI app, in your `App`'s `init`:

```swift
import SwiftUI
import Feedzzie

@main
struct MyApp: App {
    init() {
        do {
            try Feedzzie.configure(apiKey: "fz_pub_xxxxxxxx")
        } catch {
            assertionFailure("Feedzzie: \(error.localizedDescription)")
        }
        Feedzzie.config.supportEmail = "support@example.com"
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
```

In a UIKit app, make the same calls in
`application(_:didFinishLaunchingWithOptions:)`.

`configure` throws only for a key that is not public. It then talks to
`https://feedzzie.com` (with a second host for networks that block it: see
[Troubleshooting](#the-second-host)) and, in the background, reads your
board's settings with `GET /api/widget/config`. From them the board follows,
with nothing to set in your app, whether it takes anonymous votes and ideas,
whether a new idea needs a description, and whether your project reviews
ideas before they are public. They also give the accent color and whether the
"Powered by Feedzzie" footer shows, unless you set those yourself: any value
you set wins, whenever the settings arrive.

### Choose what the board asks

The defaults ask the least of the person: no email field, no comments, and
the board's rules to agree to before the first idea. Set what you want right
after `configure`:

| Setting | Default | What it does |
|---|---|---|
| `Feedzzie.config.supportEmail` | `nil` | Your support address. With it, each idea's "…" menu offers "Report", which hides the idea on the device and opens a mail to this address in the person's mail app. |
| `Feedzzie.config.requiresRulesAcceptance` | `true` | The board's rules and "I agree to the board rules" in the new-idea form. |
| `Feedzzie.config.emailField` | `.none` | `.optional` or `.required` adds an email field to the form. |
| `Feedzzie.config.commentSection` | `.hide` | `.show` shows comments on each idea. Turn it on once your team can moderate them. |
| `Feedzzie.config.boardTitle` | `nil` ("Feedback") | Your own title for the board, short enough for one line. |
| `Feedzzie.config.ideaUpdates` | `.show` | The bell and its notifications ([step 6](#6-notifications)). |

Apple's guideline 1.2 asks an app with content from its users for a way to
report it, to block abusive users and for users to agree to the rules. Keep
`requiresRulesAcceptance` on and set `supportEmail`; "Block author" shows by
itself when your Feedzzie server says who wrote each idea. See
[Report an idea, block its author, agree to the rules](../../README.md#report-an-idea-block-its-author-agree-to-the-rules).

If your board has `require_email` on, set `emailField = .required`: with no
email field the server refuses every idea. The other settings are in
[Config](../../README.md#config).

For a staging or self-hosted server, pass its URL:
`try Feedzzie.configure(apiKey: "fz_pub_xxx", environment: .custom(url))`
(see [Environment](../../README.md#environment)).

## 5. Show the board

### Push it from your own screen

The board is a screen of your app. Push it from your own navigation, for
instance from your Settings or About screen; the system's back button closes
it.

```swift
NavigationStack {
    List {
        NavigationLink {
            Feedzzie.FeedbackListView()
        } label: {
            Label("Suggestions", systemImage: "lightbulb")
        }
    }
    .navigationTitle("Settings")
}
```

The board's rows push each idea onto the same stack. If your
`NavigationStack` is driven by a typed path (`[Route]`), the rows cannot push
onto it: give it a `NavigationPath`, or push the board with a plain
`NavigationLink` as above.

On the board the person finds the ideas under status tabs, an order menu,
the bell of [notifications](#6-notifications), "My ideas" (what they sent
from this device) and a round "+" to suggest an idea. When your project
reviews ideas before they are public, a new idea shows only to the person who
sent it, as "In review", on the board and in "My ideas", until your team
approves it. See [Feedback board](../../README.md#feedback-board).

### Present it in a sheet

When your app has no navigation stack to push onto, present
`Feedzzie.FeedbackScreen()`. It brings its own stack and a **Done** button;
a swipe down does not close it. Do not wrap it in another `NavigationStack`.

```swift
.sheet(isPresented: $showsSuggestions) {
    Feedzzie.FeedbackScreen()
}
```

In a UIKit app, present the ready-made view controller:

```swift
present(Feedzzie.makeFeedbackViewController(), animated: true)
```

### More ways in

- **The roadmap:** `Feedzzie.RoadmapView()` to push, `Feedzzie.RoadmapScreen()`
  for a sheet ([Roadmap](../../README.md#roadmap)).
- **Straight to a new idea** from a deep link:
  `Feedzzie.FeedbackListView(startWithNewIdea: true)` opens the new-idea form
  once. Your app routes the link itself
  ([deep links](../../README.md#open-straight-to-new-idea-deep-links)).

### Always offer it

Show your way into the board whenever your app has a key, whatever the
network. When the server does not answer, the board shows the ideas it last
loaded or says why it cannot, and votes and new ideas wait on the device. Do
not hide the entry behind `Feedzzie.isBoardReachable`, deprecated since
0.3.4: an entry gated on it disappears during any outage
([Offer the board](../../README.md#offer-the-board)).

## 6. Notifications

From 0.4.0 the board's bar has a bell, on by default. It counts the unread
notifications on a red badge and pushes "Notifications": one for each change
of an idea the person sent from this device or voted on.

- An idea that **moved forward**, to "Planned", "In progress" or "Shipped".
- An idea **they sent** that was closed or found unlikely to build. An idea
  they only voted on says nothing when it is declined.

A notification stays unread until the person taps it (which opens the idea),
swipes it as read, or uses "Mark all as read"; opening the board or the
screen marks nothing.

### A badge for your way into the board

`Feedzzie.ideaUpdatesCount()` answers how many notifications are unread.
Show it on the row that opens the board:

```swift
struct SettingsView: View {
    @State private var unreadSuggestions = 0

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    Feedzzie.FeedbackListView()
                } label: {
                    Label("Suggestions", systemImage: "lightbulb")
                }
                .badge(unreadSuggestions)
            }
            .navigationTitle("Settings")
            .task { unreadSuggestions = await Feedzzie.ideaUpdatesCount() }
        }
    }
}
```

`.task` runs each time the list appears, back from the board included, so the
badge follows what the person read there. After a sheet, read it again when
the sheet closes:

```swift
.sheet(isPresented: $showsSuggestions, onDismiss: {
    Task { unreadSuggestions = await Feedzzie.ideaUpdatesCount() }
}) {
    Feedzzie.FeedbackScreen()
}
```

`ideaUpdatesCount()` asks the server how the followed ideas stand at most
once a minute; within the minute after a read, the board's included, it
answers from the device. When the read fails it answers the last number it
knows. It never marks anything as read, and answers 0 before `configure` and
while notifications are off.

### Turn them off

```swift
Feedzzie.config.ideaUpdates = .hide
```

The board then shows no bell, `ideaUpdatesCount()` answers 0, and nothing is
followed or kept for them. Notifications send nothing new: the ids of the
followed ideas travel on the read "My ideas" already makes. What they keep
on the device is in [Privacy](#9-privacy). See
[Notifications](../../README.md#notifications).

## 7. Appearance

The board follows light and dark mode and Dynamic Type by itself. Make it
yours with `Feedzzie.theme`, after `configure`:

```swift
Feedzzie.theme.primaryColor = .init(light: .indigo, dark: .mint)   // or .init(.indigo), .init(hex: "#6366f1")
Feedzzie.theme.fontDesign = .rounded           // .default keeps your app's own
Feedzzie.theme.cornerRadius = 14               // 10 by default
Feedzzie.theme.density = .compact              // .standard by default
Feedzzie.theme.voteIcon = "hand.thumbsup.fill" // an SF Symbol; "chevron.up" by default
```

- **`primaryColor`** is the accent: the cast vote, the "+", the chosen tab.
  Until you set it, it is your board's `primary_color`, and indigo until the
  board's settings arrive. Where white text sits on it, the board darkens the
  fill just enough for white to read (4.5:1, 7:1 with Increase Contrast),
  keeping its hue. Status labels have colors of their own. See
  [Theming](../../README.md#theming).
- **`fontDesign`** applies a design such as `.rounded` or `.serif` to the
  board's text; left at `.default` the board keeps your app's.
- **`cornerRadius`** rounds the vote pill, the roadmap's cards, banners and
  badges.
- **`density`** `.compact` tightens the board's spacing to about 70%.
- **`voteIcon`** is the symbol of every vote.

Set single properties, as above. A whole `FeedzzieTheme()` assigned after the
board's settings arrive puts back the default accent until the next
`configure`.

The "Powered by Feedzzie" footer ends the board, the roadmap and the new-idea
form. `Feedzzie.config.showBranding = false` removes it from all three.

## 8. Languages

The board ships in **English, Spanish, Portuguese, Ukrainian, German, Czech,
French, Norwegian (Bokmål), Polish, Swedish, Italian and Dutch**. iOS shows
it only in the languages your app declares, so list them in your app's
`Info.plist`, under `CFBundleLocalizations` (**Localizations** in Xcode's
Info tab); without them the board shows English:

```xml
<key>CFBundleLocalizations</key>
<array>
    <string>en</string><string>es</string><string>pt</string><string>uk</string>
    <string>de</string><string>cs</string><string>fr</string><string>nb</string>
    <string>pl</string><string>sv</string><string>it</string><string>nl</string>
</array>
```

List only the languages your app offers: the board follows the app's
language. A `boardTitle` you set shows as given, so localize it in your app
(`String(localized: "Ideas & Roadmap")`). See
[Localization](../../README.md#localization).

## 9. Privacy

### What stays on the device

- **In the Keychain:** a random anonymous id the SDK creates on first launch.
  It survives a reinstall, so the person's votes stay theirs.
- **In the SDK's own `UserDefaults` suite, `com.feedzzie.sdk`:** the ideas the
  person reported and the authors they blocked; that they agreed to the
  rules; the ideas they sent, for "My ideas"; the board's first page of public
  ideas as it last loaded, to show when the server does not answer; votes and ideas that got no answer, until they are
  sent, 30 days at most; and, for notifications, the ideas they sent or voted
  on with the last status known of each, and the notifications, read ones for
  30 days. The full list is in
  [Identity & privacy](../../README.md#identity--privacy).

### What is sent, and where

Everything goes to your Feedzzie server: `feedzzie.com`, or its second host
`feedzzie.tryhazlo.app` ([below](#the-second-host)), or your own URL.

- The anonymous id, with what the person does: ideas, votes and, when you show
  them, comments.
- An email address only when the person fills the email field, or you call
  `Feedzzie.identify(email:)`. A name, your own user id and a monthly payment
  only when you call `Feedzzie.identify(…)` or `Feedzzie.updateUser(payment:)`.
- With each request, your public key, your app's bundle id and the SDK's own
  version (`X-Feedzzie-SDK-Version`, the same in every app that uses that
  release).
- The ids of the ideas the person sent or voted on, to ask how each one
  stands, for "My ideas" and notifications.

The SDK has no tracking and no third parties. `Feedzzie.onEvent`, if you set
it, gives your app only the id of each idea, never the anonymous id, an email
or any text.

### The privacy manifest

The package bundles a `PrivacyInfo.xcprivacy`, which Xcode adds to your app's
privacy report (**Generate Privacy Report** on an archive in Xcode's
Organizer). It declares no tracking and no tracking domains, the
`UserDefaults` API for reason `CA92.1`, and the collected data types in the
table below.

### Your App Privacy answers

Answer App Store Connect's App Privacy questions with the data the SDK
collects for your app. All of it is linked to the person (through the
anonymous id) and none of it is used for tracking:

| Data type | Sent when | Purposes |
|---|---|---|
| User ID | The anonymous id, with every vote, idea and comment; your own user id when you call `identify(customID:)` | App Functionality |
| Product Interaction | The person votes | App Functionality, Analytics |
| Other User Content | The person sends an idea or a comment | App Functionality |
| Email Address | The person fills the email field, or you call `identify(email:)` | App Functionality |
| Name | You call `identify(name:)` | App Functionality |
| Purchase History | You call `updateUser(payment:)` | App Functionality |

What the SDK keeps only on the device is not collected, in Apple's terms.

### Your privacy policy

Where your privacy policy names the hosts your app talks to, name both
`feedzzie.com` and `feedzzie.tryhazlo.app`. Where it lists what stays on the
device, add what is above.

### Erase what the SDK keeps

If your app erases the person's data, erase the SDK's suite too:

```swift
UserDefaults(suiteName: "com.feedzzie.sdk")?.removePersistentDomain(forName: "com.feedzzie.sdk")
```

Do it when the person asks, also while the app runs. The SDK reads its
records in the suite again whenever the suite changed, so from 0.4.1 what is
erased stays erased: `Feedzzie.ideaUpdatesCount()` reads 0 at once, an open
board's bell and "Notifications" are empty on their next refresh, and votes
and ideas not yet sent are no longer sent. The anonymous id in the Keychain is
not part of the suite.

## 10. Troubleshooting

### The board says it cannot load

The board never shows an alert for a load. With no answer from the server
(no connection, a timeout, a 5xx, a 429) it shows the ideas it last loaded,
with "Not available right now" and "Try again", or, with nothing saved,
"Check your connection and try again." or "The board isn't available right
now. Try again later." Votes and new ideas made meanwhile wait on the device
and are sent once the board answers.

A 401, 403 or 404 means the server refuses the board: check that the key is
the public key of the right project, that it has not expired or been revoked
([step 3](#3-get-your-boards-public-key)), and that the board is on. See
[Feedback board](../../README.md#feedback-board).

### The second host

Some networks cannot reach `feedzzie.com` at times: during LaLiga matches,
Spanish ISPs block addresses it shares with other sites. With the default
`.production` environment the SDK then sends the same requests to
`feedzzie.tryhazlo.app`, a second host of the same Feedzzie service. It moves
only when it cannot connect to the first host, never on an answer from the
server and never without network, and keeps which host answered in memory
only. A network that allows only some hosts (a company proxy, a managed
device) must allow both.

To keep every request on `feedzzie.com`:

```swift
try Feedzzie.configure(apiKey: "fz_pub_xxx", environment: .production, fallback: .disabled)
```

A `.custom(URL)` environment has no second host unless you pass
`fallback: .custom(url)`. See [Connectivity](../../README.md#connectivity).

### The form refuses every idea

"An email address is required to submit." means your board has
`require_email` on: set `Feedzzie.config.emailField = .required`. "No more
ideas can be sent for now." is the board's limit on new ideas, per person or
per network. See [Config](../../README.md#config).

### No bell on the board

Notifications need 0.4.0 or later, and are off with
`Feedzzie.config.ideaUpdates = .hide`.

### The board shows English

Your app's `Info.plist` does not list the person's language under
`CFBundleLocalizations` ([step 8](#8-languages)).

### Tapping an idea does nothing

The board is on a `NavigationStack` with a typed path, which cannot take the
idea the row pushes: use a `NavigationPath` ([step 5](#5-show-the-board)).

### The package does not resolve or build

- *unknown package 'Feedzzie' in dependencies of target …*: the `package:`
  of the product is the last part of the URL, `feedzziekit`
  ([step 2](#in-a-packageswift)).
- *The package product 'Feedzzie-product' requires minimum platform version
  16.0 for the iOS platform*: your package's `platforms` must say
  `.iOS(.v16)` or later.

### Choosing and moving versions

Every release is a git tag (`0.4.1`), listed with its changes in the
[changelog](../../CHANGELOG.md). While the SDK is at 0.x, a minor release can
remove API, as 0.3.0 did, so the rule above is **Up to Next Minor Version**
(`.upToNextMinor(from: "0.4.1")`): it takes the 0.4.x fixes and never a 0.5.0.
To move to a new minor version, raise the rule by hand after reading the
README's migration notes, such as
[Migrating to 0.4.0](../../README.md#migrating-to-040). An **Exact Version**
moves only by hand.
Xcode records the version it resolved in `Package.resolved`; **File →
Packages → Update to Latest Package Versions** moves it within your rule.
Every request carries `X-Feedzzie-SDK-Version`, so the server can tell which
release an app uses.
