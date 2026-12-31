# Feedzzie iOS SDK

A Swift Package that embeds a feedback board and roadmap in your iOS / macOS app,
backed by [Feedzzie](https://feedzzie.com). Users can submit ideas, vote, and
comment; you get the signal. It comes with a privacy manifest, bundled
localization, and Keychain-backed anonymous identity from day one.

- **No external dependencies.** Pure Swift 6, strict concurrency.
- **Platform floor:** iOS 16 / macOS 13 — networking, models, and the SwiftUI views alike.
- **CI toolchain:** this repository's CI builds the declared floor (Swift tools 6.0, iOS 16 / macOS 13) on a GitHub-hosted macOS runner: it tests on macOS with Xcode 16.0 and compiles for the iOS Simulator with Xcode 16.4, the oldest Xcode there with an iOS Simulator runtime. Each release is also tested with the current Xcode, on macOS and on an iOS Simulator, before it is published.
- SwiftUI-first, with a UIKit entry point (`UIViewController`) for UIKit apps.

---

## Screenshots

| Feedback board | Roadmap | Idea + comments |
|:---:|:---:|:---:|
| ![Feedback board](Screenshots/list.png) | ![Roadmap](Screenshots/roadmap.png) | ![Idea detail](Screenshots/detail.png) |

Native SwiftUI, light + dark, accented by your `Feedzzie.theme`.

---

## Installation (Swift Package Manager)

In Xcode: **File → Add Package Dependencies…** and enter the repository URL:

```
https://github.com/mikeastwoody/feedzziekit
```

Set **Dependency Rule** to **Up to Next Minor Version** from **0.4.2**.

Or add it to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/mikeastwoody/feedzziekit", .upToNextMinor(from: "0.4.2"))
],
targets: [
    .target(
        name: "YourApp",
        dependencies: [
            .product(name: "Feedzzie", package: "feedzziekit")
        ]
    )
]
```

Then `import Feedzzie`.

---

## Configure

Call `configure` once at launch, before presenting any Feedzzie view. Use a
**public** API key (`fz_pub_*`), which you create in Feedzzie → Settings → API
Keys. The key identifies the project you create it in. Public keys are safe to
embed in a shipping binary — they can only reach `/api/widget/*` for that
project.

> **Never embed a secret `fz_live_*` key in a client app.** `configure` rejects
> any key that does not start with `fz_pub_` by throwing
> `Feedzzie.ConfigurationError.invalidKeyPrefix`.

```swift
import Feedzzie

@main
struct MyApp: App {
    init() {
        try? Feedzzie.configure(apiKey: "fz_pub_xxxxxxxx")        // .production by default
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
```

### Environment

```swift
try Feedzzie.configure(apiKey: "fz_pub_xxx", environment: .production)
try Feedzzie.configure(apiKey: "fz_pub_xxx", environment: .custom(URL(string: "https://staging.example.com")!))
```

`.production` points at `https://feedzzie.com`. Use `.custom(URL)` for
dev / staging / self-hosted backends.

`.production` also carries a fallback: `https://feedzzie.tryhazlo.app`, a second
hostname of the same Feedzzie service that the SDK uses when it cannot connect
to `feedzzie.com` (see
[Connectivity](#connectivity)). `.custom(URL)` has none, as before. To choose,
pass `fallback:` to `configure`:

```swift
// Your own second host for a custom backend (it must serve the same API).
try Feedzzie.configure(
    apiKey: "fz_pub_xxx",
    environment: .custom(URL(string: "https://api.example.com")!),
    fallback: .custom(URL(string: "https://api-2.example.net")!)
)

// No fallback: every request goes to feedzzie.com only.
try Feedzzie.configure(apiKey: "fz_pub_xxx", environment: .production, fallback: .disabled)
```

`fallback:` takes `.automatic` (the environment's own, what `configure`
without it uses), `.disabled` or `.custom(URL)`. `isBoardReachable` always
uses the environment's own, never the one passed to `configure`: with
`.production`, the same hosts as the board's default; with `.custom(URL)`,
that host only.

On `configure`, the SDK also fetches `GET /api/widget/config` in the background,
reads whether your project holds new ideas for approval, for the [board
rules](#report-an-idea-block-its-author-agree-to-the-rules), whether it
takes anonymous votes and ideas, for the board's [vote and "+"](#config), and
whether it requires a description with each idea, for the new-idea
[form](#config), and applies server-side defaults (branding, primary color) —
but any value you set yourself always wins, regardless of when the fetch
resolves: one you assign, or one other than the default that you pass to
`FeedzzieConfig(showBranding:)` or `FeedzzieTheme(primaryColor:)`. Passing an
`init` the default value (`showBranding: true`,
`primaryColor: .feedzzieDefault`) counts as not set, so a `/config` that
resolves later sets it; to keep the default against the server,
assign it. The SDK fetches `/config` once per `configure` and keeps no copy of
those defaults, so a whole `FeedzzieConfig` or `FeedzzieTheme` with the default,
assigned after the fetch resolves, overwrites the server's value until the next
`configure`: build it alongside `configure`, or assign single properties. The
email field is yours alone: see [Config](#config).

### Offer the board

Show your way into the board whenever your app has a public key, whatever the
network. When the server does not answer, the board shows the ideas it last
loaded with a notice and "Try again", or says it cannot load them, and votes
and new ideas made meanwhile wait on the device until it answers. Hide the
entry only for your own reasons, such as a setting or an age gate.

`isBoardReachable` is deprecated since 0.3.4: it still tells whether the server
returned the list, for a diagnostics screen, but do not gate the entry on it.
An entry gated on it disappears from your app during any outage, a network that
blocks the server included. The call works off the main actor and needs no
`configure`:

```swift
let answers = await Feedzzie.isBoardReachable(apiKey: "fz_pub_xxx", environment: .production)
```

It asks for the board's first idea with a 5 s timeout, sending your public key
and your app's bundle id, never the person's random id. It is sent again once
at most: after a lost connection, a 5xx, or a 429 that asks for 10 s or less,
never after a timeout. When it cannot connect to the environment's host, it
asks the fallback instead, as the board does ([Connectivity](#connectivity)).
`session` takes your own `URLSession` (`.shared` by default), and any key that
is not public answers `false` with no request.

### Connectivity

Some networks cannot reach `feedzzie.com` at times: during LaLiga matches,
Spanish ISPs block the addresses it shares with other sites. So with
`.production` the SDK **may contact a second hostname of the same Feedzzie
service, `feedzzie.tryhazlo.app`**, in another domain, with the same requests,
the same key and the same data. Mention it in your privacy policy wherever you
name the hosts your app talks to: `feedzzie.com` and `feedzzie.tryhazlo.app`.

- The SDK moves a request there only when it cannot connect to the first host:
  a timeout, a refused connection, a name that does not resolve, or a TLS
  handshake cut short. Never on an answer from the server, whatever its status,
  and never without network.
- A write that may already have reached the server is not sent again at
  once, on either host: after a timeout, an idea or a vote waits on the device
  and goes out later, at the next moment the board sends what waits, with the
  same `Idempotency-Key` for an idea, so the server stores it once
  ([Feedback board](#feedback-board)).
- While the first host's state is unknown, a read waits 4 s for it before
  moving, instead of the board's 30 s.
- After a move, a read's one retry goes to the second host and is decided by
  the second host's own failure, whatever the first host's was: a lost
  connection, a refused connection or a name that does not resolve is sent
  again there, a timeout is not.
- Once the second host answers, the SDK uses it. A read tests the first host
  every 10 minutes; writes do not test it, and stay on the second host until a
  read has. If the first host answers, every request goes back to it; if it
  fails again, the second host keeps them for another 10 minutes. The SDK
  remembers this in memory only, for each pair of hosts: nothing is written to
  the device.
- `fallback: .disabled` turns it off ([Environment](#environment)).

---

## Views

All views are nested on the `Feedzzie` type and read theming from `Feedzzie.theme`
and behaviour from `Feedzzie.config`. Push them onto your app's own
`NavigationStack`.

### Feedback board

A screen of your app: push it from your own navigation (for instance from your
About screen), and the system's back button closes it. It has no close button
of its own and is not a sheet.

```swift
// In your About / Settings screen, inside your NavigationStack:
NavigationLink {
    Feedzzie.FeedbackListView()
} label: {
    Label("Suggestions", systemImage: "lightbulb")
}
```

The board's rows push each idea's detail onto the same stack, so a stack driven
by a typed path (`NavigationStack(path: $routes)` with `[Route]`) cannot push
them: give it a `NavigationPath` instead, or push the board with a plain
`NavigationLink` as above.

- **Title**: in the navigation bar, inline beside its buttons, as Apple's
  Journal shows it; the bar keeps its height while the ideas scroll, so
  nothing above them moves. From iOS 26 the number of ideas shows under it
  ("12 ideas") when your server sends `counts`.
- **Status tabs** under the title: "All", "Open", "Planned", "In progress"
  and "Shipped", each with its number of ideas ("Open (5)") when your Feedzzie
  server sends `counts` (no numbers otherwise). Ideas in any other status show
  only under "All", with their label. The tabs scroll sideways and stay fixed
  under the bar while the ideas scroll under them, each on Liquid Glass from
  iOS 26 (a material capsule before, on a band of the bar's material that the
  ideas never show through), the chosen one tinted with your accent. A tab
  never empties the list: it shows at once the ideas the board already knows
  in it and goes to the top. On a board whose "All" fits one page (20 ideas
  by default), a tab sends no request for a minute after the board's last
  load; past it, its ideas show at once and "All" loads again behind them. On
  a longer board a tab and order shown before come back with their pages and
  send no request for a minute after their own first page loaded; past it, the
  first page loads again behind the ideas and the pages after it stay. A tab
  shown for the first time loads its own first page after the ideas known,
  with a spinner only for a tab with none known yet. A tab that cannot load
  keeps its own ideas with the notice, never another tab's.
- **Order**: a menu at the bar's trailing edge, "Most voted" (the default) or
  "Most recent". It also offers "Show hidden ideas" while anything is hidden.
  It works as a tab does: on a board whose "All" fits one page, the ideas are
  ordered on the device as the server orders them (the most votes or the most
  recent first, then the greater id), with no request for a minute.
- **My ideas**: a person button after the order, at the bar's trailing edge
  (from iOS 26 the two share one glass capsule). It pushes every idea sent from
  this device — see [My ideas](#my-ideas).
- **Notifications**: a bell before the order and "My ideas", on a glass of its
  own from iOS 26, with the number of unread notifications on a red badge. It
  pushes the changes of the ideas the user sent or voted on — see
  [Notifications](#notifications).
- **Suggest an idea**: a round "+" floating over the ideas at the bottom
  trailing corner, as in Journal, within the thumb's reach, alone: nothing is
  pinned under it. It opens the new-idea sheet. The ideas fill the screen to
  its bottom edge and pass under the "+" while they scroll; the list ends with
  room for it, so at its end the branding footer, the last idea, a board that
  cannot load and the empty board show whole above it, at any text size. A
  board with `allow_anonymous_submissions` off has no "+" and leaves no room for
  it, and its empty state does not ask for the first idea — see [Config](#config).
- **Branding footer**: the Feedzzie sign, then "Powered by **Feedzzie**", as
  the list's last row, at least 44 pt tall, opening feedzzie.com; at the
  accessibility text sizes the sign goes above the text when they do not fit
  on one line. The roadmap ends with the same footer, and the new-idea sheet
  ends its form with it, at the sheet's foot while the form is shorter than
  the sheet (from iOS 18; right after the last field before); it is never
  pinned, and the keyboard covers it rather than lifting it.
  `Feedzzie.config.showBranding = false` (or `show_branding: false` on your
  board) removes it from all three.
- **Rows**: the vote on the left with its number (filled with your accent once
  the user voted, and read as selected by VoiceOver), the title, two lines of
  description, the status and a chevron to the idea's detail. Pagination
  follows the scroll, and voting is optimistic. No word is split across two
  lines: lines break between words only, with no hyphen, and at large text
  sizes a row whose words do not fit beside the vote puts the vote above them
  and grows, and a word wider than the whole row lowers the size of its own
  text (the title, the description, or the status and topic) just enough to
  fit, never below the default size, while the row's other texts keep theirs.
  Known limitation: a single word wider than the row at every size (a very
  long compound, a URL) still breaks, inside its own text, which keeps the
  user's text size. On a board with `allow_anonymous_votes` off, the vote's
  number stands in its place as text — see [Config](#config).

Its title is "Feedback" (localized). Give it your app's own words with
`Feedzzie.config.boardTitle` — see [Config](#config).

When the ideas cannot load, the board never shows an alert. A read that loses
its connection (as on coming back from the background) is sent once more by
itself; if it still fails, an empty board says why in place of its rows with
"Try again", and a board with ideas keeps them with a short notice under its
tabs. Alerts are only for what the user did: sending an idea, voting.

The board never opens blank because the server does not answer:

- **Saved copy.** Each time the first page of "All" by "Most voted" loads, the
  board keeps it on the device: 20 ideas and 128 KB at most, public data only,
  for 30 days. When a first load gets no answer (no connection, a timeout, a
  5xx, a 429, or a first page the SDK cannot read) before the board has loaded
  any idea since it opened, the board shows that copy under "Not available
  right now. Ideas from Nov 8." with "Try again", filtered and ordered on the
  device for the tab and order chosen, with the copy's numbers on the tabs.
  The person can vote and send ideas there. A pull to refresh or "Try again"
  loads again, and a load that succeeds puts the server's ideas back. The copy
  never replaces ideas that loaded, nor shows before a load fails.
- **No copy.** The board says why with "Try again": "Check your connection and
  try again." without a connection, "The board isn't available right now. Try
  again later." for a 5xx, a 429 or a page the SDK cannot read.
- **Refused board.** A 401, 403 or 404 on the list (a revoked key, a board
  turned off or gone) shows the failure and forgets the copy.
- **Votes and ideas with no answer.** A vote or a vote removed whose request
  gets no answer (its connection fails, or a 5xx) stays as the person left it,
  with no alert. An idea sent with no answer closes the sheet with "Saved. It
  will be sent when the board is available." Both wait on the device and are
  sent again after the board's first page loads, or when `configure`'s
  `/config` answers, one at a time, oldest first, never at once after a
  timeout. The server counts a vote sent twice once, and every attempt of an
  idea carries the same `Idempotency-Key`, so feedzzie.com stores it once. An
  idea that gets a 409, the server still writing an earlier request with its
  key, waits too. Any other answer (400, 401, 403, 404, a 409 on a vote, 429)
  is handled as before. Comments are not kept.

The copy does not keep the person's own votes, which are not public: after a
launch without a connection, an idea voted on before shows not voted unless
that vote is still waiting to be sent. Voted again, its re-send gets a 409 and
the count is corrected. `FeedbackListVM.savedCopyDate` says when the copy
loaded while its rows come from it, for an app that draws its own board.

A pull to refresh within 10 s of the board's last successful load sends
nothing: the ideas stay as they are and the indicator closes. A load that
failed does not count, so the pull after it is sent. The roadmap does the same,
with its own time. The server allows 60 reads a minute per IP, which everyone
behind one carrier NAT shares.

Coming back to the board within a minute of its last successful load (from an
idea, from "My ideas") sends nothing, and the list stays where it was left,
its pages included; past that minute it loads again. On a board longer than
one page the minute is that of the shown tab's own first page, and past it
only that page loads again: the pages after it stay. So an idea deleted on the
server can stay on a page not loaded again, and a new idea that sorts below
the first page can stay out of a tab whose pages were all loaded, until a pull
to refresh. Votes cast on the board and ideas sent from it show in every tab
and order at once. An idea whose status changed on the server can stay under
its old tab for up to that minute; a pull to refresh past its 10 s brings it
at once. All of it lives in memory, for as long as the board is open: nothing
new is kept on the device.

The new-idea sheet says "Cancel" and "Submit" in words on every iOS version.
While it holds text, a swipe down does not close it, and "Cancel" asks before
discarding.

### My ideas

Pushed from the board's person button: "What you sent from this iPhone,
including what's still waiting for review." (iPad and other devices say
theirs), then one card with every idea sent from this device, newest first.
Each row has the idea's title and, at its trailing edge, a label:

| The idea | Under the title | Label |
|---|---|---|
| Awaiting review | "Sent today", "Sent yesterday" or "Sent Oct 28" | "In review" |
| Public on the board | "Published · 58 votes" | its status, as on the board ("Open"); none with `statusBadge = .hide` |
| Rejected, deleted or made private before it was public | "Not published: we decided not to put it on the board" | "Not published" |
| Public once, and no longer | "No longer on the board: we took it down" | "Not published" |
| Merged by the team into another idea | "Merged into “Dark mode”", the other idea's title (or "Merged into another idea" until the device has read it) | "Merged" |
| Sent with no answer, waiting on the device | "Saved today", "Saved yesterday" or "Saved Oct 28" | "Waiting to send" |
| Refused by the board when it was sent again | "The board didn't accept it" | "Not sent" |

The ideas waiting to be sent, or refused when they were, show on top, newest
first. They are this device's alone, so the screen asks the server nothing
about them; the board does not list them until the server has them.

The server does not say why it rejected an idea, so the row does not either.
With nothing sent, a dashed box says "No ideas yet: anything you send shows up
here, including while it's waiting for review." The rows only say how each
idea stands, and only a merged idea's row opens: a tap shows the idea it was
merged into, where its votes and comments went, as a tap on the board does,
once the device has read that idea in this session. At the accessibility text
sizes the label goes under the texts.

The screen shows what the device knows at once and then asks the server about
the ideas still in review or public, 20 ids to a request, newest first:
`GET /api/widget/ideas?ids=` for the public ones, with their status and votes,
and `GET /api/widget/ideas/status` only for the ids it left out, to tell an
idea in review from one that is gone, and one gone that the team merged into
another (`merged_into`). An idea not published is not asked about again; a
merged one is, since the idea it was merged into can go too, and then it reads
"Not published". That is one read per 20 ideas when they are all public and
two at most, 10 with a full record; a device with nothing left to ask about
sends nothing. When some ideas were merged, one more
`GET /api/widget/ideas?ids=` per 20 of the ideas they were merged into reads
their titles, unless the load already listed them. After a load the screen
waits 10 s for every 20 ideas it asked about (50 s with a full record), and as
long for every 20 ideas whose titles it read, before it asks again, whether it
is opened again or pulled to refresh: at most 12 reads a minute, under the
board's worst. A load that
fails keeps the rows with a short notice and "Try again", which asks at once,
never an alert.

What the screen needs stays on the device, in the SDK's `com.feedzzie.sdk`
suite: each idea's id, title, the date it was sent, and the status and votes
it had the last time the server listed it, and for a merged idea the id and
title of the idea it was merged into; the newest 100 ideas. Only the ids
reach the server. A device upgraded from 0.2.x or 0.3.0 starts from what those
versions kept: its ideas in review show at once, and the other ideas it sent,
whose titles they did not keep, show once the server lists them as public.

"My ideas" needs a server whose `GET /api/widget/ideas` reads `ids`, as
feedzzie.com's does since 2026-11-03. An older server ignores `ids` and answers
the board's first page, of which the SDK keeps only the ideas it asked about.
There an idea the device kept without its title (one of the other ideas a
device upgraded from 0.2.x or 0.3.0 sent) has no title to show unless it is on
that page, so it does not appear, and the screen can read as empty.

### Notifications

The bar's bell pushes "Notifications": one notification for each change of an
idea the user sent from this device or voted on, as an app's notification
center keeps them:

- an idea that **moved forward**, to "Planned", "In progress" or "Shipped";
  each step is a notification of its own;
- an idea **they sent** that was closed or found unlikely to build, with the
  idea's own status ("Closed", "Unlikely to build"). An idea they only voted
  on says nothing when it is declined.

The screen has a large title, "Mark all as read" in the bar, and two groups,
newest first: **New**, the unread ones, each with a dot in your accent, and
**Earlier**, the read ones. Each row has the idea's title, the status it moved
to on the board's badge (shown even with `statusBadge = .hide`: it is the
news), "Your idea" or "You voted" and when the change was found ("2 h ago",
"yesterday", "Nov 12"), and opens the idea's detail. With none it says what
will show there. The bell's badge counts the unread ones, and the bell is not
there while the feature is off.

- **Unread until read.** A notification stays unread until the user taps it
  (which opens the idea), swipes it as read, or uses "Mark all as read".
  Opening the board or the screen marks nothing. A read one swipes back to
  unread.
- **Thirty days.** A read notification stays on the device for 30 days after
  it was read, then goes; an unread one stays until it is read. The device
  keeps 200 at most, the oldest read ones going first.
- **When changes are found.** On opening the board, from what the device
  knows, and after a page of ideas loads: its rows, and the followed ideas it
  did not list, asked by id (`GET /api/widget/ideas?ids=`, 20 ids a request,
  the read "My ideas" uses) once a minute at most. A new tab or order that
  loads nothing finds nothing.
- **A network failure makes no notification.** Only a read that succeeded
  changes what the device knows; a read that fails leaves it as it was. The
  rows paint from the device, with a copy of each idea's title, also offline.
- **Upgrading.** An idea sent from this device before 0.4.0 starts from the
  status "My ideas" last saw, so one that moved on since notifies once. A vote
  cast before 0.4.0 is not on the device: it starts, with no notification,
  from the status the board shows the first time the server says the person
  voted on it (`POST /api/widget/votes/batch`, which the board already sends
  with each page); its next change notifies. From then on each vote is
  followed when it is cast, and taking it back stops following the idea.
- **Ideas the person cannot see.** An idea they reported, or by an author they
  blocked, never shows. One the server no longer lists (rejected, deleted or
  made private) is forgotten with its notifications and no notice; one of
  theirs still in review is kept until it is public.
- **Accessibility.** VoiceOver reads each row as one element ("Unread, Dark
  mode, Shipped, Your idea, 2 hours ago"), offers the swipe's action, and says
  the bell's count ("Notifications, 3 unread"). At the accessibility text
  sizes the badge and its words stack under the title, nothing is cut, and
  "Mark all as read" keeps only its icon, with its words for VoiceOver.

**A badge for your way into the board.** `Feedzzie.ideaUpdatesCount()` answers
how many notifications are unread, for instance on the row that opens the
board:

```swift
.task { suggestionsBadge = await Feedzzie.ideaUpdatesCount() }
```

It reads the same ids the same way, at most once a minute (within the minute,
the board's read included, it answers from the device), answers the last number
it knows when the read fails, and marks nothing as read. It answers 0 with no
request before `configure` and while the feature is off.

**What stays on the device.** The ids of the ideas sent from this device or
voted on, with the last status the device knows of each, 200 at most
(`com.feedzzie.sdk.ideaUpdates`), and the notifications, 200 at most
(`com.feedzzie.sdk.ideaUpdates.notifications`), both in the `com.feedzzie.sdk`
suite. Nothing new is sent: the ids travel on the read "My ideas" uses, and
the server already has those ideas and votes. Turn it off with
`Feedzzie.config.ideaUpdates = .hide`: the board shows no bell, the count
answers 0, and nothing is followed or read for it.

### Roadmap

Groups ideas by status into columns: **open → under consideration → in progress
→ shipped**. There is no dedicated roadmap endpoint — the board is built by
fetching the ideas list once and grouping it by `status`. On iOS the columns
scroll horizontally and snap, and the board scrolls down when a column is taller
than the screen; elsewhere they stack vertically. Tapping a card
opens the idea detail.

```swift
NavigationStack {
    Feedzzie.RoadmapView()
}
```

`closed` and `unlikely_to_build` ideas are **excluded** from the roadmap board
(it is a forward-looking "what we're building" view); they still appear in
`FeedbackListView` with their status badge. `planned` ideas get no column
either: they show on the board, under its "Planned" tab.

### Idea detail

`FeedbackListView` and `RoadmapView` push this automatically, but it is also a
public entry point if you want to deep-link to one idea:

```swift
NavigationStack {
    Feedzzie.IdeaDetailView(idea: idea)
}
```

It shows the idea's status, title and description, a wide vote button that says
what it does and how many voted ("Vote · 43 votes", "Voted · 43 votes"), and,
with `commentSection = .show`, a paginated comments section with threaded
replies, a "Team" badge on official replies, and a "pending review" notice when
the project moderates comments. A vote cast there is the board's; a detail
opened on its own asks whether the user voted. On a board with
`allow_anonymous_votes` off, a plain line with the number ("43 votes") stands
in the button's place — see [Config](#config). "Report" and "Block author" are
in the "…" menu of its bar.

Its status, title and description lower their own size like a row's when a
word is wider than its line. Known limitation: in German at the largest
accessibility text size, the vote button, which does not fit its size, and
very long compounds in the title can still break with a hyphen on iOS 26.x.

---

## Open straight to "new idea" (deep links)

To send a user from a deep link directly into the submit-idea form — even on a
cold launch — pass `startWithNewIdea: true` to `FeedbackListView`:

```swift
Feedzzie.FeedbackListView(startWithNewIdea: true)
```

The sheet is presented once on first appearance and will not reopen when the user
dismisses it. It does not open once your board's `/config` has turned
`allow_anonymous_submissions` off — see [Config](#config). Feedzzie does **not**
parse URLs itself — your app owns its deep-link routing (URL scheme, universal
link, notification, Spotlight, …) and simply maps the destination to this flag:

```swift
struct FeedbackScreen: View {
    let openNewIdea: Bool   // set by your deep-link handler

    var body: some View {
        NavigationStack {
            Feedzzie.FeedbackListView(startWithNewIdea: openNewIdea)
        }
    }
}
```

---

## Present modally (standalone)

Push the board when you can (see [Feedback board](#feedback-board)).
`FeedbackListView` / `RoadmapView` expect a host `NavigationStack`; when your app
has none to push onto, present the self-contained screens in a `.sheet` or
`.fullScreenCover`. They bring their own stack and a **Done** button, in words on
every iOS version. A swipe down does not close `FeedbackScreen`: it closes from
"Done".

```swift
.sheet(isPresented: $showFeedback) {
    Feedzzie.FeedbackScreen()      // or Feedzzie.RoadmapScreen()
}
```

Don't wrap these in another `NavigationStack`.

### UIKit

For UIKit apps, get a ready-to-present `UIViewController` (iOS 16+). It carries
its own navigation, so present it rather than pushing it onto a
`UINavigationController`, where it would show a second bar:

```swift
let vc = Feedzzie.makeFeedbackViewController()   // or makeRoadmapViewController()
present(vc, animated: true)
```

---

## Migrating to 0.4.0

Code written for 0.3.8 compiles unchanged. What a person sees changes:

1. **The board's bar shows a bell** that pushes "Notifications", on by
   default — see [Notifications](#notifications). To keep the board as it
   was, set `Feedzzie.config.ideaUpdates = .hide`.
2. **The device keeps the last status it knows** of each idea the user sent
   or voted on, and their notifications, read ones for 30 days
   (`com.feedzzie.sdk.ideaUpdates`, `com.feedzzie.sdk.ideaUpdates.notifications`).
   If your privacy policy lists
   what stays on the device, add it; nothing new is sent, so your App Privacy
   answers do not change. If your app erases its data, erase the
   `com.feedzzie.sdk` suite as before.
3. **Optional: a badge.** `await Feedzzie.ideaUpdatesCount()` gives the number
   of unread notifications to show on your way into the board.
4. **Every request carries `X-Feedzzie-SDK-Version`**, the SDK's version, the
   same in every app: no data of the person, the device or your app.

## Migrating to 0.3.4

The way into the board must not depend on the server answering. Code written
for 0.3.3 compiles unchanged, but a `nil` from `submitIdea` no longer always
means a failure. Check four things:

1. **Stop gating your entry on `isBoardReachable`**, deprecated: show it
   whenever your app has a public key ([Offer the board](#offer-the-board)).
   The compiler warns where you call it.
2. **The board keeps public ideas, and votes and ideas not yet sent, in the
   `com.feedzzie.sdk` suite** (`com.feedzzie.sdk.boardCopy`,
   `com.feedzzie.sdk.unsentVotes`, `com.feedzzie.sdk.unsentIdeas`). If your app
   erases its data, erase that suite as before, and mention it in your privacy
   policy if it lists what stays on the device.
3. **A vote or an idea that gets no answer no longer raises an alert.**
   `submitIdea` returns `nil` in three cases. With `errorMessage` set, the
   board refused the idea. With `pendingNotice` set and no `errorMessage`, it
   was saved and will be sent later, so a form of your own should close as on
   a success: `pendingNotice` being set is the sign that it was saved. A call
   made while another submission is running (`isSubmitting`) returns `nil` and
   sends nothing, so a form of your own should disable Submit while
   `isSubmitting`. Called again with the same title and description while it
   waits, `submitIdea` sends it with the same `Idempotency-Key`, so it is not
   stored twice. `onEvent` reports it once the server confirms it, possibly on
   a later launch.
4. **A self-hosted server must honour `Idempotency-Key` on
   `POST /api/widget/ideas`**, or an idea sent again after a timeout or a 5xx
   may be stored twice. feedzzie.com honours it: for a key it has stored, it
   answers 200 with that idea when the title and description are the same,
   422 when they are not, and 410 when the idea was deleted, rejected or made
   private; while it still writes the first request with that key, it answers
   409, and the idea waits on the device to be sent again. A server that does
   not know the header ignores it, and nothing else changes for it.

## Migrating to 0.3.0

0.3.0 stops publishing what the server does not serve and asks for less by
default. What it keeps on the device stays where it was: the same anonymous id
in the Keychain, so the person's votes stay theirs, and the same ideas in
review, reported ideas, blocked authors and agreed rules in the
`com.feedzzie.sdk` suite.

1. **The closed loop is internal.** Its routes do not exist on the server, so
   the SDK no longer offers it. Delete any line that used it:
   `Feedzzie.config.closedLoop` and `autoSubscribeOnVote` (and their `init`
   parameters), `Feedzzie.subscribe(ideaID:)`, `unsubscribe(ideaID:)`,
   `pendingUpdates()`, `markUpdatesSeen()`, `ChangelogView`, `ChangelogScreen`,
   `ChangelogVM`, `ChangelogResponse`, `makeChangelogViewController()`,
   `Idea.subscribed`, `shippedAt`, `releaseNote` (and their `init` parameters),
   the `Feedzzie.Event` cases `.subscribed`, `.unsubscribed` and
   `.changelogOpened`, and the view models' `subscribedByIdeaID`,
   `isSubscribed(_:)`, `pendingUpdatesCount`, `loadPendingUpdates()`,
   `markUpdatesSeen()`, `subscribed`, `isTogglingSubscribe` and
   `toggleSubscribe()`.
2. **`FeedzzieAPIClient` and `AnonymousIdentity` are internal.** If your app
   built a client to see whether the board answers, call
   [`Feedzzie.isBoardReachable`](#offer-the-board), which
   sends the same request with a 5 s timeout and one retry at most (deprecated
   since 0.3.4: do not gate the entry on it).
3. **The defaults ask for less.** `commentSection` is `.hide`, `emailField` is
   `.none` and `requiresRulesAcceptance` is `true`. Set each one you want
   otherwise:

   ```swift
   Feedzzie.config.commentSection = .show
   Feedzzie.config.emailField = .optional
   Feedzzie.config.requiresRulesAcceptance = false
   ```
4. **`require_email` no longer changes `emailField`.** If your board has it on,
   set `emailField = .required`: see [Config](#config). The SDK no longer
   offers `EmailFieldRequirement(requireEmail:)`: set the case you want.
5. **The server's settings now reach the SDK.** `branding` is a JSON object on
   the server, which 0.2.x could not read, so `/config` failed on every board
   and your `primary_color` and `show_branding` were never applied. Anything
   you set in `Feedzzie.theme` and `Feedzzie.config` still wins, a value you
   pass to their `init` included. The default passed to an `init` counts as not
   set: a `/config` that resolves later sets the value, and a whole
   `FeedzzieConfig` or `FeedzzieTheme` with the default, assigned after it
   resolves, overwrites the server's value until the next `configure`: see
   [Environment](#environment).

## Migrating to 0.2.2

Nothing to change at the call site. Check three things:

1. **Load failures are not in `errorMessage` any more.** If your app reads
   `FeedbackListVM.errorMessage` itself, it now carries only the failures of
   what the user did (sending an idea, voting). Why the ideas could not load
   is in `FeedbackListVM.loadErrorMessage`, and `retryLoad()` loads again
   what failed. The board shows both itself, never in an alert.
2. **UI tests.** `feedzzie.list.newIdea` is now the round "+" at the bottom
   trailing corner; its label is still "Suggest an idea". The board has no
   `feedzzie.titleHeading` any more: its title is the navigation bar's (the
   roadmap keeps the heading). A failed load shows
   `feedzzie.list.loadError` with `feedzzie.list.retry` on an empty board, and
   `feedzzie.list.loadNotice` with `feedzzie.list.loadNotice.retry` with
   ideas on screen.
3. **Retries.** If your app builds its own `FeedzzieAPIClient` (internal since
   0.3.0), `maxRetries` is now 1 by default (it was 3) and is one budget for every cause: a call
   is sent again once at most. A 429 is waited only up to 10 s, a 5xx or a
   lost connection sends again only a read, and a write is never sent again
   after a 5xx. Passing a larger `maxRetries` still sends a call again once
   per cause at most.

The board asks for the large title (`navigationBarTitleDisplayMode(.large)`)
whatever the screen that pushed it uses, as Journal does. Since 0.2.4 it asks
for an inline title instead (`.inline`), whatever that screen uses.

## Migrating to 0.2.0

The board is now a screen you push, not a sheet. Most apps change one call
site:

1. **Push the board.** Where you presented `Feedzzie.FeedbackScreen()` in a
   `.sheet` from a screen that already has a `NavigationStack`, push
   `Feedzzie.FeedbackListView()` instead:

   ```swift
   // 0.1.x
   .sheet(isPresented: $showFeedback) { Feedzzie.FeedbackScreen() }

   // 0.2.0
   NavigationLink { Feedzzie.FeedbackListView() } label: { Text("Suggestions") }
   ```

   If your stack uses a typed path, switch it to `NavigationPath`: the board's
   rows push `Idea` values onto it. Keep `FeedbackScreen` only where there is
   no stack to push onto; it now closes from "Done", never with a swipe down.
2. **The `+` and the filter menu are gone.** "Suggest an idea" is the wide
   button at the bottom (the round "+" there since 0.2.2; still
   `feedzzie.list.newIdea` for UI tests); the status filter is the row of
   tabs (`feedzzie.list.tab.<status>`, and `feedzzie.list.tab.all`); the
   order and "Show hidden ideas" are in the bar's sort menu
   (`feedzzie.list.sort`). Update UI tests that tapped
   `feedzzie.list.filter`.
3. **Detail.** "Report" and "Block author" moved to the bar's "…" menu
   (`feedzzie.detail.moreActions`); the vote is `feedzzie.detail.vote`.
4. **New status.** `IdeaStatus` gains `.planned`, which 0.1.x decoded as
   `.unknown("planned")`. An exhaustive `switch` over `IdeaStatus` in your
   code needs the new case.
5. **Sheets in words.** The SDK's sheets show "Cancel", "Submit" and "Done"
   as text on iOS 26 too, instead of the ✕ and ✓ glyphs; UI tests that looked
   for the glyph buttons by role should look for those labels or the existing
   identifiers.
6. **Server.** The tab numbers come from `counts` and "Most recent" from
   `sort=recent` on `GET /api/widget/ideas`. Against a server without them,
   the tabs show no numbers, and "Most recent" gets the server's usual
   most-voted order.

---

## Theming

`Feedzzie.theme.primaryColor` is a light/dark color pair used as the accent
throughout the UI. The default is derived from your project's `primary_color`
(from `/config`); override it any time:

```swift
Feedzzie.theme.primaryColor = .init(light: .blue, dark: .teal)
Feedzzie.theme.primaryColor = .init(.indigo)                 // same in both schemes
Feedzzie.theme.primaryColor = .init(hex: "#6366f1")          // from a hex string
```

A vote the user has cast (on a row and on the detail), the round "+" that
suggests an idea and, from iOS 26, the submit sheet's "Submit" draw white on a
solid fill of the accent. That fill keeps
your colour when white reaches 4.5:1 on it (7:1 with Increase Contrast);
otherwise its lightness is lowered, hue and chroma kept, until white does, in
light and in dark. An accent that is a text colour, light in dark mode, needs
nothing more: the board lowers it under white. Status labels do not use the
accent: each status has its own ink on its own fill, readable at 4.5:1 in light
and in dark. On iOS a vote not cast sits on the system's translucent fill
(`secondarySystemFill` in light, `tertiarySystemFill` in dark), which shows on
the screen's background and on a sheet's alike. The status tabs sit on glass,
each name in the primary ink, the chosen one tinted with the accent.

---

## Config

`Feedzzie.config` controls behaviour. The defaults ask for the least: no email,
no comments, and the board's rules with the first idea. Any value you assign
wins:

```swift
Feedzzie.config.emailField = .optional         // .none (default) | .optional | .required
Feedzzie.config.allowUndoVote = true           // tap an upvoted idea to remove the vote (DELETE /votes)
Feedzzie.config.statusBadge = .show            // .show | .hide — status badge on rows
Feedzzie.config.commentSection = .show         // .hide (default) | .show — comments (and their count) on the detail screen
Feedzzie.config.boardTitle = String(localized: "Ideas & Roadmap")   // nil (default) = "Feedback"
Feedzzie.config.ideaUpdates = .show            // .show (default) | .hide — the bell, "Notifications" and ideaUpdatesCount()
```

`boardTitle` titles `FeedbackListView`, `FeedbackScreen` and
`makeFeedbackViewController()`. Localize it in your app (the SDK shows the
string as given); `nil` or a blank string keeps the SDK's localized "Feedback".
On the board it is the navigation bar's inline title (see
[Large text](#large-text)), which takes a single line between the bar's
buttons: a title that does not fit ends in an ellipsis, so give the board a
short title (the Hazlo app shortens its English title to "Ideas & Roadmap").

With `commentSection = .hide` the detail screen shows no comments, no composer
and no comment count.

**Your board's `require_email` setting.** `emailField` is always what you set:
`require_email` on never turns the field on, and off never lowers `.required`.
So if your board has it on, set `Feedzzie.config.emailField = .required`. Left
at `.none`, the form has no email field and the server refuses every idea: the
form stays open with what the person wrote, an alert says "An email address is
required to submit.", and the console logs what to change (subsystem
`com.feedzzie.sdk`). With `.optional`, the same happens when the field is left
empty.

**Your board's `require_description` setting.** The SDK's form follows it from
`/config`, with nothing to set. With it on, the description field reads
"Description" instead of "Description (optional)", its footer says "Required:
at least 20 characters." with a count of the characters typed ("12/20", a check
mark from 20), and "Submit" stays disabled until the description is long
enough. Characters are counted as the server counts them: Unicode code points
of the text without its leading and trailing whitespace, so an emoji counts as
one and whitespace alone as nothing. `FeedbackListVM.submitIdea` refuses a
shorter description without a round trip, with `errorMessage` "Describe your
idea in at least 20 characters." Until `/config` answers, when it fails and
from a server that predates the field, the description stays optional; if the
server then refuses the idea for its description, the alert says the same, in
the user's language, never the server's English.

**Your board's limits on new ideas.** When the server takes no more ideas for
now (a 429: the board's daily limit per person, `max_submissions_per_day`, its
hourly limit per network or its anti-fraud check), the form stays open with
what the person wrote and its alert says "No more ideas can be sent for now.
Try again in about 5 hours." It never says the person sent too many: a limit
per network can stop someone who sent none. The wait comes from
`Retry-After`: in minutes under an hour, rounded up, and in hours to the
nearest from an hour ("about 24 hours" for a full day); without it, "Try again
later." `FeedbackListVM.errorMessage` carries the same text for a form of
your own; votes and comments keep their own messages.

**Your board's `allow_anonymous_submissions` and `allow_anonymous_votes`
settings.** The SDK's views follow them from `/config`, with nothing to set. With
submissions off, the board has no "+", `startWithNewIdea: true` does not open the
form once `/config` has said off, and the empty board does not ask for the first
idea; a form already open stays open with what the person wrote, and the server's
refusal shows in an alert. With votes off, the rows and the detail show the number
as text, which VoiceOver reads with no button. Until `/config` answers, when it
fails and when a field is missing, everything shows. A `VoteButton` you place in
your own views does not follow these settings.

### Report an idea, block its author, agree to the rules

Apple's guideline 1.2 asks apps with user-generated content for a way to report
it, to block abusive users and for users to agree to the rules. The board
itself does not change: everyone's ideas show and people vote, and with
approval turned on for your project, your team reviews each idea before it is
public.

```swift
Feedzzie.config.supportEmail = "support@example.com"   // nil (default) = no Report
Feedzzie.config.requiresRulesAcceptance = false         // true (default) = the rules in the form
```

**Report.** With a support address, each idea's detail offers "Report" in the
"…" menu of its bar. Reporting hides the idea on this device at once
and closes its detail. When the device can send mail from the Mail app, it
opens a mail to that address in the user's mail app (a `mailto:` link), with
the idea's title and identifier and your app's name already written, in the
user's language. When it cannot (no Mail app, or no account in it), an alert
gives the address and the idea's identifier, with "Copy address", "Open email
app" and "OK". The report reaches you only by mail: the SDK sends nothing
itself.

**Block author.** When your Feedzzie server sends who wrote each idea (an
opaque `author_ref`, never the anonymous id), the detail's "…" menu offers
"Block author" after "Report", and so does the row's context menu. After the user confirms
("You won't see their ideas on this device anymore. They won't be notified."),
every idea of that author, the team's included, stops showing on this device.
It never shows on the ideas this device sent, and an older server that sends
no `author_ref` gets no "Block author" at all.

**Show hidden ideas.** While anything is reported or blocked, the board's
sort menu offers "Show hidden ideas", which shows it all again.

**Board rules.** With `requiresRulesAcceptance`, on by default, the new-idea form
shows the board's rules (zero tolerance for objectionable content and abusive
users, no personal information, removal and blocking for whoever breaks them)
and a switch, "I agree to the board rules". "Submit" stays disabled until it is
on. Once an idea is sent, the agreement is kept on this device and the form
shows only the rules; a new version of the rules in a later SDK asks again.

The rules also say what your board does with a new idea, as `/config` reports
it in `settings.require_approval`, your project's approval setting. With
approval turned on they say "We review every idea before it's public"; with it
off, the server's default, they say "Your idea is public as soon as you send
it" instead. Until `/config` answers, or if it fails, they say neither: only
what the person must not send and that whatever breaks the rules is removed and
its sender blocked. A form already open changes its rules as soon as `/config`
answers. From a server that answers without `require_approval`, the form
promises the review, as 0.3.0 did on every board: on such a server, a board that
publishes at once needs approval turned on for its project, or
`requiresRulesAcceptance = false`. None of this asks anybody to agree again,
since the three texts ask the same of the person.

Reported ideas, blocked authors, the ideas this device sent and the agreement
stay on the device, in the SDK's own `UserDefaults` suite (`com.feedzzie.sdk`).

**Ideas in review.** When your board reviews each idea before it is public, the
server answers a new idea with `pending: true`. The board then says the idea
arrived and will be published once reviewed, and keeps showing it on top of
"All", only on the device that sent it, with a dashed "Yours" where the vote
would be, an "In review" label and no votes or actions.
Each time the board opens it asks the server how the review of those ideas
stands (`GET /api/widget/ideas/status`, sending only their identifiers, the 20
most recent): an approved idea takes its place on the board, and a rejected,
deleted or private one leaves; if the request fails, nothing changes. After 90
days an idea leaves "In review" anyway, as a safety net. A server that sends no
`pending` gets what 0.1.4 did (the idea goes on top of the board at once), and
a board that publishes ideas at once shows nothing different. What the board
needs to show those ideas (identifier, title, description, date sent) stays on
the device, in the same suite.

---

## Identify users (optional)

Associate the anonymous user with a profile so comments can show a name and you
can segment by your own user id or by MRR. All calls are idempotent sparse merges
(only the fields you pass are sent; nothing you previously set is erased) and
fire-and-forget (they never block the UI).

```swift
Feedzzie.identify(email: "ada@example.com", name: "Ada", customID: "user_123")
Feedzzie.updateUser(payment: .monthly(9.99))   // .weekly / .monthly / .yearly → payment_per_month (MRR)
```

---

## Analytics events

Forward user actions to your own analytics without wiring up the UI — set one
callback. Events carry **only the affected idea's id** (never the anonymous user
id, email, or free-text content), so nothing sensitive leaves the SDK:

```swift
Feedzzie.onEvent = { event in
    switch event {
    case .ideaSubmitted(let id): analytics.track("feedback_submitted", ["idea": id])
    case .voted(let id):         analytics.track("feedback_voted", ["idea": id])
    default: break   // feedbackListOpened, roadmapOpened, ideaDetailOpened, unvoted, commentPosted
    }
}
```

A vote or an idea that waited on the device because it got no answer reports
its event when the server confirms it, which can be on a later launch.

---

## Identity & privacy

- The SDK generates an anonymous `UUID` on first launch and persists it in the
  **Keychain** (on macOS, the app's data-protection keychain), so it survives app reinstalls. It is sent in request bodies, or
  in the `X-Widget-Anonymous-Id` header of `GET /votes`, never in a URL, and is
  never exposed in any list response.
- A **`PrivacyInfo.xcprivacy`** manifest is bundled in the package. It declares
  no tracking and no tracking domains; the `UserDefaults` Required Reason API
  (`CA92.1`, used to remember which ideas the user reported or sent,
  the ideas they sent that await review, every idea they sent with how it
  stood last (for "My ideas"), the last status known of each idea they
  sent or voted on and its notifications (for "Notifications"), which authors they blocked
  and that they agreed to the board rules; of all this only the ids of the
  ideas they sent or voted on reach your backend, to ask how each one stands);
  and the
  data that is sent to your Feedzzie backend, all linked to the user: the
  anonymous id (plus your own user id when you call `identify` with `customID`),
  what the user writes (ideas, comments) and their votes, plus — only when the
  user fills the email field or you call `identify` / `updateUser` — email, name
  and monthly payment. All of it is for App Functionality; the votes, declared
  as Product Interaction, are for Analytics too. The SDK sends your app's
  bundle id to scope the API key, and its own version in the
  `X-Feedzzie-SDK-Version` header (such as `0.4.0`), so your backend can tell
  which release of the SDK a request comes from. That is the SDK's version, the
  same in every app built with it, never your app's version: it names no
  person, device or app.
  Remember to reflect the same data in your own App Privacy answers.
- The board also keeps, in the same `com.feedzzie.sdk` suite and only on the
  device:
  - `com.feedzzie.sdk.boardCopy`: the board's first page of "All" by "Most
    voted" as it last loaded, to show when the server does not answer. Public
    data only (each idea's id, title, description, status, votes, comment
    count, date, topic and author reference, the tabs' numbers), never what
    the person did with an idea; 20 ideas and 128 KB at most, for 30 days. A
    SHA-256 of the public key and the server's URL ties it to its board: a
    copy of another key or server is never shown.
  - `com.feedzzie.sdk.unsentVotes`: per idea, the vote the person wants and
    when, for a vote that got no answer; 100 at most, for 30 days.
  - `com.feedzzie.sdk.unsentIdeas`: per idea that got no answer, its
    `Idempotency-Key`, title, description, the email the person wrote if any,
    when, the same SHA-256 of the board it was sent to (it is sent again only
    to that board), and whether the board refused it when it was sent again;
    10 at most, for 30 days.
  - `com.feedzzie.sdk.ideaUpdates`: per idea the person sent from this device
    or voted on, its id, whether they sent it and the last status the device
    knows of it, for "Notifications"; 200 at most, the oldest followed going
    first. Only the ids reach your backend, on the read "My ideas" uses.
    Taking a vote back forgets that idea, and with
    `Feedzzie.config.ideaUpdates = .hide` nothing is added to it.
  - `com.feedzzie.sdk.ideaUpdates.notifications`: per change of those ideas,
    the idea's id and title, its new status, whether they sent it, when the
    device found the change and when they read it; 200 at most, each read one
    for 30 days. Nothing of it is sent.

  Each entry goes once it is sent, when it expires, and when your app empties
  the suite, even while it runs: the SDK's next read finds it empty, and no
  write brings back what was erased. The copy goes too when the key or the
  server change, or when the server refuses the board. A vote or an idea can
  reach your backend up to 30 days after the person made it; nothing else
  leaves the device that did not before, so your App Privacy answers do not
  change. Data processed only on the device is not collected, in Apple's
  terms. A board already open keeps the ideas it read in memory until it
  closes; its bell and "Notifications" are empty from their next refresh.

---

## Localization

UI copy ships translated in **English, Spanish, Portuguese, Ukrainian, German,
Czech, French, Norwegian (Bokmål), Polish, Swedish, Italian, and Dutch**, with
English as the source/fallback language. Strings resolve against the package's
own resource bundle. Your app must list the languages it wants in
`CFBundleLocalizations` (Info.plist) — iOS only picks a translation for a
language the host app declares, so without them the SDK shows English:

```xml
<key>CFBundleLocalizations</key>
<array>
    <string>en</string><string>es</string><string>pt</string><string>uk</string>
    <string>de</string><string>cs</string><string>fr</string><string>nb</string>
    <string>pl</string><string>sv</string><string>it</string><string>nl</string>
</array>
```

Spanish uses neutral (tuteo) phrasing; Czech, Polish, French, Norwegian,
Swedish, Italian and Dutch use the informal address (ty / ty / tu / du / du /
tu / je). The vote count ("48 votes") follows CLDR plural rules in all twelve
languages.

---

## Large text

The views follow Dynamic Type up to the largest accessibility size (AX5). Rows
and cards clamp an idea's title and description to two lines so the board stays
scannable, but at the accessibility sizes (AX1–AX5) they wrap in full instead of
ending in an ellipsis; metadata that no longer fits on one line (status badge,
topic) stacks. The status tabs never cut their names: the row scrolls further;
fixed under the bar, they follow the text up to AX2 and no further, and a touch
and hold on one shows its name in the Large Content Viewer. The detail's vote
button wraps its words. The board's round "+" follows the text up to xxxLarge
and no further, as the system's bar buttons do, and a touch and hold on it
shows "Suggest an idea" in the Large Content Viewer. The board's title is the
navigation bar's inline title at every size, as in Apple's own apps. It takes
a single line between the bar's buttons, and a title that does not fit ends in
an ellipsis: your `boardTitle` must fit on that line (the Hazlo app shortens
its English title to "Ideas & Roadmap"). At the accessibility sizes the roadmap
shows its title as a heading at the top of the content, where it wraps, and the
bar shows none. It does the same at any text size, and with Bold Text, when the
title does not fit with room to spare on the bar's large title line on the
current screen (a long title such as "Vorschläge und Roadmap" on a 402 pt
iPhone).

---

## API surface summary

```swift
// Configuration
try Feedzzie.configure(apiKey: "fz_pub_xxx", environment: .production)   // .production | .custom(URL)
try Feedzzie.configure(apiKey: "fz_pub_xxx", environment: .production, fallback: .disabled)   // .automatic | .disabled | .custom(URL)
await Feedzzie.isBoardReachable(apiKey: "fz_pub_xxx", environment: .production)   // deprecated: Bool, for diagnostics only

// Identity
Feedzzie.identify(email:name:customID:)
Feedzzie.updateUser(payment: .monthly(9.99))

// Theming / config (mutate freely; the UI reads them live)
Feedzzie.theme.primaryColor = .init(light:dark:)
Feedzzie.config.emailField = .optional         // .none (default) | .optional | .required
Feedzzie.config.allowUndoVote = true
Feedzzie.config.statusBadge = .show            // .show | .hide
Feedzzie.config.commentSection = .show         // .hide (default) | .show
Feedzzie.config.boardTitle = "Ideas"           // nil (default) = "Feedback"
Feedzzie.config.supportEmail = "support@example.com"   // nil (default) = no "Report"
Feedzzie.config.requiresRulesAcceptance = false         // true (default) = the board rules in the form

// Views (nested on the Feedzzie type)
Feedzzie.FeedbackListView()                    // board: tabs + order + suggest + vote (push it)
Feedzzie.FeedbackListView(startWithNewIdea: true)   // open the submit sheet on launch
Feedzzie.RoadmapView()                         // status-grouped roadmap board
Feedzzie.IdeaDetailView(idea:)                 // one idea, with comments under commentSection = .show
Feedzzie.FeedbackScreen()                      // standalone (own NavigationStack, "Done") — for .sheet
Feedzzie.RoadmapScreen()                       // standalone roadmap — for .sheet

// Your own UI
FeedbackListVM().savedCopyDate                 // Date? while the board shows its saved copy
```

---

## Releases

Each release is published here as one commit with its version's tag
(`0.4.2`), which is what Swift Package Manager resolves; a published tag never
moves. [CHANGELOG.md](CHANGELOG.md) lists what each version changes.

## Development

`scripts/ci.sh` runs the package's tests on macOS and compiles it for the iOS
Simulator, as CI does. `scripts/ci-ios.sh` runs the package's tests and a
subset of the Example app's UI tests on an iPhone 18 Pro simulator of its own,
created on the newest iOS runtime installed and deleted at the end (it needs
`xcodegen` and `jq`). The Example's `FeedzzieDemoVideoUITests` drives the
taps of the SDK's demo video; its header has the commands to record it. To
report a bug, suggest an idea or propose a change, see
[CONTRIBUTING.md](CONTRIBUTING.md); to report a security problem, see
[SECURITY.md](SECURITY.md).

---

## License

See [LICENSE](LICENSE).
