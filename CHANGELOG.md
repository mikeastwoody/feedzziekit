# Changelog

Notable changes to FeedzzieKit (the `Feedzzie` Swift package). From 0.3.1, the
first public release, each version is tagged in git with its number; the
entries before it are kept as history.

## [Unreleased]

## [0.4.3] - 2026-12-30

On the Mac, the anonymous id no longer makes macOS ask for the keychain's
password and the new-idea form is grouped; everywhere, the board's counts leave
out the ideas this device hides.

### Added

- **How to contribute:** `CONTRIBUTING.md` says how to report a bug, suggest an
  idea and propose a change, and that a pull request is read as a proposal that,
  if accepted, lands in the next version credited to its author. Issue forms for
  bug reports and ideas, a pull request template, and links to the private
  vulnerability report and the ideas board when opening an issue. The README's
  Development section points to it. The SDK does not change.
- **The demo video's taps as a UI test:** `FeedzzieDemoVideoUITests` opens the
  board from the Example's About screen (`FZ_DEMO_SCREEN=about`), votes, sends
  an idea and opens "My ideas" (`FZ_DEMO_MY_IDEAS=video`: only the idea merged
  into "Dark mode"), with pauses for a recording. It runs only with
  `FZ_RECORD_DEMO_VIDEO=1`, and CI does not run it. The SDK does not change.

### Changed

- **On macOS the anonymous id lives in the app's data-protection keychain**,
  not the login keychain, so a Mac app no longer makes macOS ask for the
  keychain's password. An id already in the login keychain moves over on first
  read, so nobody loses their ideas. An unsigned or ad hoc build, which macOS
  refuses the data-protection keychain (`errSecMissingEntitlement`), stores
  nothing and uses a fresh id per call, as with no Keychain. iOS is unchanged.
  The SDK asks for no new data.
- **The new-idea form on macOS is grouped**, as on iOS: each field takes the
  width of its row, with the section titles above, instead of labels in a
  column beside narrow fields. The branding footer keeps its place at the
  bottom. iOS does not change.
- **Install from `https://github.com/mikeastwoody/feedzziekit`**, Up to Next
  Minor Version from 0.4.2 (`.upToNextMinor(from: "0.4.2")` with
  `.product(name: "Feedzzie", package: "feedzziekit")`): the README, the
  integration guide and the QuickStart sample say so, and `SECURITY.md` links
  to that repository's private vulnerability reports. The license holder is
  Feedzzie. The guide's "Erase what the SDK keeps" now says what 0.4.1
  changed: what the app erases while it runs stays erased. The SDK does not
  change.
- CI on a GitHub-hosted runner compiles for the iOS Simulator with Xcode 16.4 (Xcode 16.0 has no iOS Simulator runtime there); the macOS tests stay on Xcode 16.0, and the README's "CI toolchain" line says so.

### Fixed

- **The board's counts leave out the ideas this device hides**, by a blocked
  author or reported by the person: the numbers on the status tabs and the
  "12 ideas" under the title no longer count them, so "Open (5)" no longer
  sits above four rows. A hidden idea on a page not loaded yet still counts
  until it loads, since only then does the device know its author. Nothing new
  is stored or sent.

## [0.4.2] - 2026-12-02

"My ideas" says when the team merged an idea into another, and opens that
idea.

### Added

- **An idea the person sent that the team merged into another idea** reads
  "Merged into “Dark mode”" in "My ideas", with the other idea's title, and the
  label "Merged", instead of "Not published". A tap on that row opens the idea
  it was merged into, where its votes and comments went, as a tap on the
  board does; the other rows still open nothing. Until the device has read the
  other idea's title (offline, or the read failed) the row says "Merged into
  another idea". New texts in every language the SDK ships.
- The SDK reads the optional `merged_into` of `GET /api/widget/ideas/status`
  (feedzzie.com sends it for a merged idea whose main idea the board shows),
  keeps that id and the main idea's title with the idea in the
  `com.feedzzie.sdk` suite, and reads the title with
  `GET /api/widget/ideas?ids=`, one more read per 20 merged-into ideas when
  there are any. Without `merged_into` an idea gone is "Not published", as
  before. The public API is the same.

## [0.4.1] - 2026-11-26

Erasing the SDK's data while the app runs now really erases it.

### Fixed

- **An app that empties the `com.feedzzie.sdk` suite while it runs**, whole
  or key by key, as an "Erase all data" does, no longer gets the erased data
  back. Until now the SDK read its records only once, at launch, and kept
  working on that copy: the bell and `Feedzzie.ideaUpdatesCount()` kept the
  erased notifications, and the SDK's next write (a new notification, one
  marked read, a vote followed) saved the erased followed ideas and
  notifications again; they were only gone if the app quit before that. Now
  each record reads the suite again whenever it changed, before every write
  too, so the count reads 0 at once, an open board's bell and "Notifications"
  are empty on their next refresh, and nothing erased comes back. The same
  holds for "My ideas", the ideas in review, the reported ideas, blocked
  authors, the ideas this device sent and the agreed rules (the new-idea form
  asks for the rules again), and the votes and ideas not yet sent, which are
  no longer sent after the erase, even by a re-send already under way.
  Nothing new is stored or sent, and the public API is the same.

## [0.4.0] - 2026-11-25

"Notifications": the board's bell tells the person when an idea they sent
from this device or voted on moves forward, and when an idea they sent is
declined, in a screen of its own with read and unread, and the app can read
how many are unread for a badge. It is computed on the device: nothing new is
sent, and the server is the same.

### Added

- **A bell in the board's bar**, before the order and "My ideas" (on a glass
  of its own from iOS 26), with the number of unread notifications on a red
  badge: from iOS 26 the bar's own badge, before it a badge the bell's label
  draws inside its own bounds, so the bar never cuts it.
- **"Notifications", the screen the bell pushes.** One notification for each
  change of an idea the person follows:
  - an idea they sent or voted on that moved forward, to "Planned", "In
    progress" or "Shipped", each step on its own;
  - an idea they sent that was closed or found unlikely to build, with the
    idea's own status. An idea they only voted on says nothing when it is
    declined.

  A large title, "Mark all as read" in the bar, and two groups, newest first:
  "New" (unread, with a dot in the host's accent) and "Earlier" (read). Each
  row has the idea's title, its new status on the board's badge, "Your idea"
  or "You voted" and when the change was found, and opens the idea. A
  notification stays unread until the person taps it, swipes it as read or
  marks all as read; opening the board or the screen marks nothing, and a
  read one swipes back to unread. With none, the screen says what will show
  there. VoiceOver reads each row as one element and offers the swipe's
  action; at the accessibility text sizes nothing is cut and "Mark all as
  read" keeps only its icon. Native controls: a grouped `List`, swipe
  actions, the bar's own title and button. Texts in the SDK's twelve
  languages.

  Changes are found on opening the board and after a page loads, never on a
  tab change that loads nothing, and only a read that succeeded changes
  anything, so a network failure never makes a notification. An idea sent
  before 0.4.0 starts from the status "My ideas" last saw; a vote cast before
  it starts, with no notification, from the status the board shows the first
  time the server says the person voted on it. Ideas reported, by a blocked
  author, or no longer public never show.
- **`Feedzzie.ideaUpdatesCount()`**, for a badge on your way into the board:
  how many notifications are unread. It asks the server how the followed
  ideas stand at most once a minute (`GET /api/widget/ideas?ids=`, 20 ids a
  request, the read "My ideas" uses), answers the last number it knows when
  that read fails, and marks nothing as read.
- **`Feedzzie.config.ideaUpdates`**, `.show` by default. `.hide` leaves the
  bell out, makes the count 0 and adds nothing to the device.
- **The device keeps the last status it knows** of each idea the person sent
  or voted on (`com.feedzzie.sdk.ideaUpdates`, 200 ideas at most) and the
  notifications, with a copy of each idea's title so they paint with no
  network (`com.feedzzie.sdk.ideaUpdates.notifications`, 200 at most; a read
  one goes 30 days after it was read), in the `com.feedzzie.sdk` suite. Only
  the ideas' ids reach the server, and it already has those ideas and votes:
  no new data type, so App Privacy answers do not change. The README and the
  privacy manifest's comment list it.
- **Every request says which release of the SDK sent it**, in an
  `X-Feedzzie-SDK-Version` header (`0.4.0` for this one), so the backend can
  tell the SDKs apart. It is the SDK's version, the same in every app built
  with it, never the app's: it names no person, device or app. The README and
  the privacy manifest's comment, which list what the SDK sends, say so.

### Changed

- **The internal `pendingUpdates()` reads the device's own record** of the
  ideas the person sent or voted on, instead of crossing the closed loop's
  subscriptions with `/changelog`, a route the server does not have. The
  closed loop stays internal and hidden.

## [0.3.8] - 2026-11-25

A board longer than one page (more than 20 ideas by default) keeps the pages
of each status tab and order. Until now, coming back to a tab, or to the board
from an idea more than a minute after its last load, kept only its first page:
the list jumped up, and scrolling down loaded again the pages already seen. A
board whose "All" fits one page works as in 0.3.5. No public API changes,
nothing new is kept on the device, and the server is the same.

### Fixed

- **A tab of a long board comes back with its pages.** The board remembers,
  for each status tab and order it showed, the ideas in the order the server
  sent them, how many pages it loaded and whether more remain, for as long as
  it is open.
  - Within a minute of the tab's last load, coming back to it sends no
    request, and scrolling on asks for the page after the last one loaded,
    not the second page again.
  - Past the minute, its ideas show at once and its first page loads again
    behind them, with no spinner: the first page takes its place at the top
    and the pages after it stay, so the list does not jump. This also covers
    coming back to the board from an idea or from "My ideas".
  - A new tab or order still starts at the top of the list.
  - A vote or a new idea shows in every tab at once, as in 0.3.5.
  - An idea deleted on the server can stay on a page that was not loaded
    again, and an idea added elsewhere that sorts below the first page (a
    new idea with no votes under "Most voted", for example) can stay out of
    a tab whose pages were all loaded, until a pull to refresh, which starts
    the tab again from its first page.

## [0.3.7] - 2026-11-16

### Added

- **Italian and Dutch.** The board, the roadmap, "What's New", "My ideas", the
  new-idea form and the board rules come in Italian and Dutch, with the
  informal address (tu / je), as the other languages use, and the counts
  ("1 voto", "2 voti"; "1 stem", "2 stemmen") follow each language's plural
  rules. A host app that lists `it` or `nl` in `CFBundleLocalizations` shows
  them instead of English. The SDK now ships twelve languages.

### Changed

- **The anonymous id of `GET /api/widget/votes` travels in a header.** The
  internal `FeedzzieAPIClient.hasVoted(ideaId:anonymousId:)` sends it in
  `X-Widget-Anonymous-Id` and only `idea_id` in the query, so it no longer
  lands in the server's request logs with the URL. The board does not call
  this route today (it asks `POST /votes/batch`). No public API changes.

### Fixed

- **One malformed idea no longer empties the board.** The board's page, "My
  ideas", the roadmap and the changelog read each idea on its own: an idea
  without its `id`, `title`, `status` or `created_at`, or with one of another
  type, is left out and the others are shown. `description`, `subscribed`,
  `shipped_at`, `release_note` and `author_ref` of another type read as none
  instead of costing the idea. Each idea left out is written to the console
  (subsystem `com.feedzzie.sdk`, category `decoding`) with the field at fault
  and never its value. Before, one such idea failed the whole page, in every
  app at once.
- **A first page that does not read is a board with no answer.** It shows the
  board's saved copy when there is one, with "The board isn't available right
  now. Try again later." in the user's language, never "Failed to decode the
  server response: …". A first page none of whose ideas reads is one too: it
  never shows an empty board or replaces the saved copy. A next page that
  does not read keeps the ideas shown, with the same notice; one none of whose
  ideas reads is skipped. No public API changes.

## [0.3.6] - 2026-11-14

The new-idea form follows the board's new `require_description` setting, and
every refusal of a new idea says in the user's language what happened. The
server's `require_description` and its daily limit of ideas per person are on
feedzzie.com from its next deploy; against a server without them, the form is
the one of 0.3.5. No public API changes.

### Added

- **A required description.** On a board whose `/config` has
  `require_description` on, the description field reads "Description" without
  "(optional)", its footer says "Required: at least 20 characters." with a
  count of the characters typed ("12/20", a check mark from 20), and "Submit"
  stays disabled until it is long enough. The count is the server's: Unicode
  code points of the trimmed text, so an emoji counts as one and whitespace
  alone as nothing. `FeedbackListVM.submitIdea` refuses a shorter description
  without a round trip. Off until `/config` answers, when it fails, and when
  the field is missing.

### Changed

- **The server's refusal of a description is localized.** A 400 "Description
  is required" or "Description must be at least 20 characters" (a board that
  turned the setting on after `/config` answered) says "Describe your idea in
  at least 20 characters." in the user's language, never the server's English.
- **A 429 on a new idea says the limit and when to try again.** Instead of
  "Rate limit reached. Try again in 86000s.", the form stays open with what
  the person wrote and its alert says "No more ideas can be sent for now.
  Try again in about 5 hours.", the wait taken from `Retry-After` (minutes
  under an hour, hours to the nearest from then on, "Try again later."
  without it). It reads the same for the board's daily limit per person, its
  hourly limit per network and its anti-fraud check, whatever the server's
  text, so it never says the person sent too many.
  `FeedbackListVM.errorMessage` carries it for a form of your own. Votes and
  comments keep their messages.

## [0.3.5] - 2026-11-11

A status tab or an order no longer makes the board blink. Until now each one
emptied the list, showed "Loading ideas…" for as long as the server took to
answer, and sent two reads, `GET /ideas` and `POST /votes/batch`, even when
the board already had every idea; a vote could look undone for a moment
after coming back to a tab. No public API changes, nothing new is kept on the
device, and the server is the same.

### Fixed

- **A new status tab or order never empties the board.** It shows at once the
  ideas the board already knows in that tab, in the server's order, and goes
  to the top of the list; never another tab's ideas.
  - On a board whose "All" fits one page (20 ideas by default), a tab or an
    order sends no request for a minute after the board's last successful
    load: its ideas come from "All", filtered and ordered on the device as the
    server orders them (the most votes or the most recent first, then the
    greater id). Past the minute they show at once and "All" loads again
    behind them, with no spinner; if it no longer fits one page, the tab's
    own page loads after it.
  - On a longer board the tab's first page loads after the ideas known and
    takes their place. A tab with no idea known yet shows the spinner, as
    before.
  - A tab that cannot load keeps its own ideas with the notice under the
    tabs and "Try again"; one with none known says why in place of the rows.
  - A page of the tab or order before that arrives late is dropped, as
    before.
- **Votes and new ideas stay in every tab.** The board keeps the ideas it
  loaded, the votes cast on them and the ideas sent from it for as long as it
  is open, so a vote never goes back after a tab change, and
  `POST /votes/batch` asks only about ideas the board has not seen. A tab's
  page asked for before the server took a vote keeps that vote's count, and a
  vote that waited on the device shows in every tab once it is sent.
- **Coming back to the board** from an idea or from "My ideas" within a minute
  of its last successful load sends nothing, and the list stays where it was
  left, its pages included. Past the minute it loads again, as before.
- The minute counts on the continuous clock. A pull to refresh keeps its
  10 s, and an idea whose status changed on the server can stay under its old
  tab for up to that minute; a pull to refresh past its 10 s brings it at once.

### Changed

- **`FeedbackListVM`, for an app that draws its own board:** `ideas` no longer
  empties for `setStatusFilter(_:)` or `setSort(_:)`; it holds the tab's known
  ideas until its page arrives. `isLoadingInitial` stays `false` while a whole
  board loads behind the ideas on screen. `loadInitial()` still always loads;
  on a board whose "All" fits one page it asks for "All", which refreshes
  every tab.

## [0.3.4] - 2026-11-11

The way into the board no longer depends on the server answering: during an
outage, a network that blocks the server or a timeout, the board shows the ideas
it last loaded, and votes and ideas wait on the device until the server answers.
Code written for 0.3.3 compiles unchanged and `isBoardReachable` warns where you
call it, but a `nil` from `submitIdea` no longer always means a failure. See
"Migrating to 0.3.4" in the README.

### Changed

- **Offer the board whenever your app has a public key.**
  `Feedzzie.isBoardReachable` is deprecated: it still says whether the server
  returned the list, for a diagnostics screen, but an entry gated on it
  disappears from your app during any outage. The README's "Check the board
  before offering it" is now "Offer the board".
- **A vote or an idea that gets no answer raises no alert.** No answer means its
  connection failed (a cancelled request aside) or the server answered a 5xx.
  - A vote, or a vote removed, stays as the person left it.
  - An idea closes the new-idea sheet with "Saved. It will be sent when the
    board is available." `submitIdea` returns `nil` with no `errorMessage`
    while it waits, and sets `pendingNotice`, the sign that the idea was saved
    to be sent later; `nil` with `errorMessage` set still means the board
    refused it. A call made while another submission is running
    (`isSubmitting`) returns `nil` and sends nothing, so a form of your own
    should disable Submit while `isSubmitting`. Called again with the same
    title and description while it waits, `submitIdea` sends it with the same
    `Idempotency-Key`, so a form of your own that stays open does not store it
    twice.
  - An idea that gets a 409, the server still writing an earlier request with
    its key, waits on the device too.
  - Any other answer (400, 401, 403, 404, a 409 on a vote, 429) is handled as
    before.
  - `onEvent` reports `.voted`, `.unvoted` and `.ideaSubmitted` when the server
    confirms them, which can be on a later launch.
  - With the fallback host, a write after a timeout is still not sent again at
    once on either host: it waits on the device instead of ending in the
    board's usual error (README, "Connectivity").
- **A 5xx or a 429 on the board's first load says so in the person's
  language**: "The board isn't available right now. Try again later." It used
  to show the client's English description.

### Added

- **The board's saved copy.** Each load of the first page of "All" by "Most
  voted" keeps it on the device (`com.feedzzie.sdk.boardCopy`).
  - It holds 20 ideas and 128 KB at most, for 30 days, and public data only:
    never what the person did with an idea.
  - When a first load gets no answer (no connection, a timeout, a 5xx or a 429)
    and no ideas are on screen, the board shows it under "Not available right
    now. Ideas from Nov 8." with "Try again". It is filtered and ordered on the
    device for the tab and order chosen, with its numbers on the tabs, and the
    person can vote and send ideas there.
  - It never replaces ideas that loaded. A server that refuses the board (401,
    403, 404) makes the board forget it, and a copy of another key or server is
    never shown.
  - `FeedbackListVM.savedCopyDate` says when it loaded while its rows show.
- **Votes and ideas wait on the device and are sent again**
  (`com.feedzzie.sdk.unsentVotes`, 100 at most; `com.feedzzie.sdk.unsentIdeas`,
  10 at most; each for 30 days).
  - They are sent after the board's first page loads, or when `configure`'s
    `/config` answers, with no watch on the network.
  - One re-send runs at a time, oldest first, and stops at the first write with
    no answer, a 429, or a 409 on an idea. A write is never sent again at once
    after a timeout.
  - A vote the board shows is sent as a tap, so a 409 never counts it twice.
  - An idea the board refuses when it is sent again shows in "My ideas" as "Not
    sent" ("The board didn't accept it"). One waiting shows there as "Waiting to
    send" ("Saved today").
- **Every `POST /api/widget/ideas` carries `Idempotency-Key`**, a UUID per
  draft, the same on every attempt and on the re-send. For a key it has
  stored, feedzzie.com answers 200 with that idea when the title and
  description are the same, 422 when they are not, and 410 when the idea was
  deleted, rejected or made private; while it still writes the first request
  with that key, it answers 409. A self-hosted server that ignores the header
  can store an idea sent again after a timeout or a 5xx twice.
- Nine strings in the ten languages, and the privacy manifest's comment names
  the three new keys. No new data type is collected: what leaves the device is
  what left it before, possibly later.

## [0.3.3] - 2026-11-10

The board stays reachable when `feedzzie.com` is not: during LaLiga matches,
Spanish ISPs block its addresses, and Hazlo hid its board for the whole match.
The public API only grows: code written for 0.3.2 compiles unchanged.

### Added

- **A fallback host.** When the SDK cannot connect to its host, it sends the
  same request to a second hostname of the same Feedzzie service, in another
  domain (`feedzzie.tryhazlo.app` for `.production`), and stays on it: a read
  tests the first host every 10 minutes, and writes do not test it, so they
  stay on the second host until a read has.
  Every request of the board does, and so does `isBoardReachable` (with the
  environment's own fallback), so an app that checks the board before
  offering it keeps offering it.
  - It moves only when the connection fails: a timeout, a refused connection,
    a name that does not resolve, a TLS handshake cut short. An answer from the
    server, whatever its status, and no network never move it. A lost
    connection is sent again to the same host, as before.
  - An idea, a vote or any other write moves only when it surely never left
    (the name did not resolve or the host refused the connection). After a
    timeout it may have reached the server, so it is not sent again anywhere:
    a duplicate idea is worse than an error.
  - While the first host's state is unknown, a read waits 4 s for it before
    moving, instead of the board's 30 s. Measured with a host that never
    answers, the board check answers through the fallback in about 4 s.
  - Moving does not spend the one retry. After a move, that retry goes to the
    second host and is decided by the second host's own failure, whatever the
    first host's was: a lost connection, a refused connection or a name that
    does not resolve is sent again there, a timeout is not. When both fail,
    the call ends in the first host's error.
  - It is kept in memory, shared by every client in the app with the same two
    hosts: nothing is written to the device and no new data is sent.
- **`Feedzzie.FallbackHost`**, with `.automatic` (the environment's own:
  Feedzzie's second hostname for `.production`, none for `.custom(URL)`),
  `.disabled` and `.custom(URL)`, passed with the new
  `configure(apiKey:environment:fallback:)`. `configure` without `fallback:`
  and `isBoardReachable` use `.automatic`; `isBoardReachable` never uses the
  fallback passed to `configure`.

### Privacy

- With `.production` the SDK may contact a second hostname of the same
  service, `feedzzie.tryhazlo.app`. The data, its purposes and its recipient
  do not change, and the privacy manifest declares the same; name the second
  host in your app's privacy policy if it lists the hosts your app talks to
  (README, "Connectivity").

## [0.3.2] - 2026-11-05

The "+" and the vote obey your board's settings. No public API or server change
comes with this, and on a board with both settings on nothing changes.

### Fixed

- **The "+" and the vote follow `allow_anonymous_submissions` and
  `allow_anonymous_votes` from `/config`.** The SDK decoded both and ignored
  them, so on a board with either off the control showed and then failed with
  the server's 403.
  - With `allow_anonymous_submissions` off, the board has no "+" and the list
    leaves no room for it. `startWithNewIdea: true` does not open the form once
    `/config` has said off, and the empty board keeps its title without asking
    for the first idea. A form already open stays open with what the person
    wrote, and the server's refusal shows in the usual alert.
  - With `allow_anonymous_votes` off, the vote is not a control in the rows or
    in the detail. The number stays as text, because the board still sorts by
    votes: in the vote's slot in a row, so the text beside it does not move, and
    on a plain line in the detail. VoiceOver reads "43 votes" with no button.
  - Until `/config` answers, when it fails and when a field is missing,
    everything shows as before. Nothing is kept: each `configure` starts over.

## [0.3.1] - 2026-11-03

This is the first public release, and it changes the documentation, the license
holder and the CI's pinned checkout; the SDK does not change.

- The repository is ready to publish: the license names its holder, the
  README says how to install the package, `SECURITY.md` says how to report a
  vulnerability privately, and the code comments describe the server only as
  a client sees it. The SDK does not change.

## [0.3.0] - 2026-11-03

Ahead of the first public release, the SDK stops publishing what the server
does not serve and asks for less by default. What the device keeps stays where
it was: the same anonymous id in the Keychain, and the same ideas in review,
reported ideas, blocked authors and agreed rules in the `com.feedzzie.sdk`
suite.
README: "Migrating to 0.3.0".

### Removed (breaking)

- **The closed loop is internal**, because `POST`/`DELETE /ideas/{id}/subscribe`,
  `POST /subscriptions/batch` and `GET /changelog` do not exist on the
  server: `Feedzzie.subscribe(ideaID:)`, `unsubscribe(ideaID:)`,
  `pendingUpdates()`, `markUpdatesSeen()`; `ChangelogView`, `ChangelogScreen`,
  `ChangelogVM`, `ChangelogResponse`, `makeChangelogViewController()`;
  `Idea.subscribed`, `shippedAt`, `releaseNote`, with their `init` parameters;
  `Feedzzie.Event.subscribed`, `.unsubscribed`, `.changelogOpened`;
  `FeedzzieConfig.closedLoop` and `autoSubscribeOnVote`, with their `init`
  parameters; `FeedbackListVM.subscribedByIdeaID`, `isSubscribed(_:)`,
  `pendingUpdatesCount`, `loadPendingUpdates()`, `markUpdatesSeen()`;
  `IdeaDetailVM.subscribed`, `isTogglingSubscribe`, `toggleSubscribe()`. The
  code, its stores and its tests stay, for 0.4.0 to rebuild on.
- **`FeedzzieAPIClient` and `AnonymousIdentity` are internal.** To see whether a
  board answers, use `Feedzzie.isBoardReachable` (below).
- **`EmailFieldRequirement.init(requireEmail:)` is gone.** The SDK no longer
  reads `require_email` into `emailField`, so nothing called it: set the case
  you want.

### Changed (breaking)

- **The defaults ask for less:** `commentSection` is `.hide`, `emailField` is
  `.none` and `requiresRulesAcceptance` is `true`.
- **`/config` never changes `emailField`.** `require_email` on used to turn the
  field on; now it neither raises what the app set nor lowers it (`false` is the
  server's default, so lowering would make `.required` unreachable). A board
  with `require_email` on needs `emailField = .required`: left at `.none`, the
  server refuses each idea, the form keeps what the person wrote, an alert says
  an email is required, in their language, and the console logs what to change.
  The same happens with `.optional` when the field is left empty.

### Added

- **"My ideas"**, from a person button after the order in the board's bar:
  every idea sent from this device, newest first, the ones still in review
  included, each with how it stands. In review: "Sent today" (or yesterday, or
  the day) and "In review". Public: "Published · 58 votes" and its status, as
  the board labels it. Rejected, deleted or made private: "Not published", and
  that we decided not to put it on the board, or that we took it down if it
  was public; the server does not say why it rejected an idea, so neither does
  the row. With nothing sent, a dashed box says so. The screen asks the server
  about the ideas still in review or public (one not published is not asked
  about again), 20 ids at a time, `GET /ideas?ids=` for the public ones and
  `GET /ideas/status` only for the ids it left out: one read per 20 ideas when
  they are all public, two at most, and none on a device with nothing left to
  ask about. It keeps only the ideas it asked about, as a server older than
  `ids` answers its first page instead. After a load, opening the screen again
  or pulling to refresh sends nothing for 10 s per 20 ideas asked about (50 s
  with the full record): 12 reads a minute at most. A load that fails keeps
  the rows with a notice and "Try again", which asks at once. Each idea's
  id, title, date sent and last status and votes stay on the device, in the
  `com.feedzzie.sdk` suite (the newest 100), and only the ids reach the server:
  no new data type, so the privacy manifest declares nothing new. A device
  upgraded from 0.2.x or 0.3.0 keeps its ideas in review, which show at once,
  and finds the other ideas it sent once the server lists them as public; the
  board still shows the ideas in review on top with "In review", as before.
  Localized in the ten languages. Internal: the board is its only way in.
- `Feedzzie.isBoardReachable(apiKey:environment:session:)`: whether the board
  answers, for an app that offers it only when it would open. The board's first
  idea, with a 5 s timeout and one retry at most, under the rules of 0.2.2; off
  the main actor, with no `configure` and never the person's random id.
- The privacy manifest declares the votes, as Product Interaction, for App
  Functionality and Analytics. Reflect it in your App Privacy answers.
- **A pull to refresh within 10 s of the screen's last successful load sends
  nothing**, on the board and on the roadmap, each with its own time: what is
  on screen stays and the indicator closes. A load that failed does not count,
  so the pull after it is sent. The first load, a new status tab or order, a
  next page and the loads the SDK starts on its own go out as before. The
  server allows 60 reads a minute per IP, shared by everyone behind one carrier
  NAT and by every app on FeedzzieKit; a pull sends 1 read on the board when
  its ideas are the same (3 at most: a new idea adds its votes, an idea in
  review its status) and 1 on the roadmap. While the loads succeed, one
  person's pulls now load at most 6 times a minute, where each pull used to
  send its reads.

### Changed

- **The branding footer carries the Feedzzie sign and ends the content.**
  "Powered by Feedzzie" now starts with the sign, a speech bubble with a vote
  arrow in indigo (`#6366F1`, the same in light and dark), a vector image in
  the package's new asset catalog (`Resources/Brand.xcassets`). The wording is
  in the kit's secondary ink, which reaches 4.5:1 wherever the footer shows
  (#6C6C70 in light, 5.2:1 on white and 4.69:1 on the new-idea sheet's
  #F2F2F7; #A1A1A6 in dark; the system's secondary label read 3.3–3.4:1 in
  light) and "Feedzzie" in bold in the primary ink, in all ten languages, with
  the text at the caption size (it was caption 2). It is at least 44 pt tall
  and all of it still opens `https://feedzzie.com`; VoiceOver
  reads the same "Powered by Feedzzie" link, with the sign hidden. The sign
  grows with the text, and at the accessibility sizes, where the text no
  longer fits on one line beside it, it goes above the text, which wraps.
  The opaque bar pinned under the board and the roadmap is gone, at every
  text size: the footer is the board's last row, and the list ends with room
  for the "+", so the "+" never covers it; it ends the roadmap and its
  loading and empty states; and it ends the new-idea sheet's form, at the
  sheet's foot while the form is shorter than the sheet (from iOS 18; right
  after the last field before), scrolling with the fields: it is never pinned,
  and the keyboard covers it rather than lifting it. `showBranding` still
  removes it everywhere. No API changes.

### Fixed

- **The board rules no longer promise a review the board does not do.** They
  said every idea is reviewed before it is public, but a project publishes each
  new idea at once unless approval is turned on, and it is off by default. The
  new-idea form now reads `settings.require_approval` from `/config`: a board
  with approval on keeps the review in its rules, and one that publishes at once
  says instead that the idea is public as soon as it is sent, in the SDK's ten
  languages. Until `/config` answers, or if it fails, the rules say nothing of
  when an idea is public, and a form already open changes them as soon as
  `/config` answers. From a server that answers without `require_approval`, the
  form keeps the rules that promise the review. The three texts ask the same of
  the person, so nobody who agreed to the rules is asked again. The public API
  does not change.
- **`/config` failed to decode on every real board.** The server's `branding` is
  a JSON object, `{}` by default, and the SDK read a string, so `primary_color`
  and `show_branding` never reached it. They do now; whatever the app set in
  `Feedzzie.theme` and `Feedzzie.config` still wins, a value passed to their
  `init` included. The default passed to an `init` counts as not set: a `/config`
  that resolves later sets the value, and a whole `FeedzzieConfig` or
  `FeedzzieTheme` with the default, assigned after it resolves, overwrites the
  server's value until the next `configure`.
- A new value from the server no longer costs an app its board. An unknown
  `IdeaReviewStatus` no longer throws, and its idea stays "In review"; a missing,
  `null` or unreadable `WidgetConfig` field takes the value that leaves the SDK as
  it was; an idea's counts read 0 when `null`, as their columns allow, and a topic
  keeps its name without a colour or counts as none; `counts` or `pagination` that
  cannot be read leave the list loaded; a comment's team flag defaults to `false`;
  a vote stays when the JSON object the server answers does not read as a vote;
  and a posted comment answered without `pending` is not lost, though the answer
  must still carry the comment.
- A new idea that failed lost what the person wrote: on iOS 27 the board's alert
  closed the new-idea sheet to show itself. The sheet now shows the alert and
  stays open with the text.
- Docs: the public key identifies the project, not the organization, and the
  widget settings, moderation and board configuration are the project's too.
- The status tabs hid and slid sideways on a pull to refresh: a pull that
  started on the row of tabs ran a reload of its own, after barely 30 pt, with
  the tabs moved out of their band and its spinner over them, and sideways
  movement of the finger scrolled the row and stayed, until "All" was cut or
  off the screen and the row started at "Open". The pull now belongs to the
  list alone, and the row ignores a drag that starts more vertical than
  sideways, so a thumb's drift no longer scrolls it; a sideways swipe still
  scrolls the row and a tap still selects a tab. Measured with the board's UI
  tests on the iOS 26.5 and iOS 27.0 simulators: after three pulls on the
  tabs, each drifting 40 pt sideways, and three pulls on the list, "All" is
  whole and in its place, on the whole screen, in a sheet, at the largest text
  size and with the pre-iOS 26 design forced, and the row does not move during
  any of the list's reloads; a tab chosen far along the row stays chosen and
  in place, and a row scrolled by hand stays where it was left, through two
  reloads. A pull that starts on the tabs no longer reloads the board: in a
  sheet it drags the sheet, and can close it, as a pull on the navigation bar
  does. The call site and the public API do not change.
- A pull on the roadmap whose reload outlasted it lost the columns to a
  "Network error: cancelled" alert; the pull now runs in its own task, as on
  the board. Measured with the roadmap's UI test on the iOS 26.5 simulator,
  with a 4 s reload sent more than 10 s after the load: before, the alert
  showed and 0 of 5 cards stayed; now no alert shows, the 5 cards stay and
  the indicator stays open until the reload ends.

## [0.2.4] - 2026-10-29

The board's list fills the screen down to its bottom edge, as in Apple's
Journal, and its header holds still while it scrolls: its title is now inline
in the bar. Nothing changes at the call site or in the public API.

### Fixed

- The board's header shook on short drags: the large title flickered between
  large and small several times a second, stopped halfway into the bar drawn
  over the back button and the small title, and the status tabs jumped with
  it (in a sheet, as an app pushes the board inside its own Settings sheet,
  and on the whole screen). On iOS 26 and later the system's large title
  stops wherever a short drag leaves it, and the tabs fixed under the bar
  move with the bar's height. The board's title is now inline in the bar,
  beside its buttons, with the number of ideas under it from iOS 26, as
  Journal's bar shows them: the bar keeps its height, the tabs stay where
  they are, and no title passes over the bar's buttons. Before iOS 26 the
  inline title is centred with no subtitle, and the "All" tab carries the
  number, as before.
- The last idea showed cut by a band at the bottom: since 0.2.3 the "+" sat
  in a band of its own under the list, so the list never reached the bottom
  of the screen and the idea at its bottom edge was cut there. The list now
  fills the screen down to its bottom edge and the round "+" floats over it,
  as in Journal: the rows pass under the "+" while they scroll, and the list
  ends with room for the "+" and its margins, so scrolled to its end the last
  idea, a board that cannot load and the empty board show whole above it, at
  any text size. It is the same button (the system's prominent glass button
  from iOS 26, its prominent bordered one before, at least 44 pt, "Suggest an
  idea", `feedzzie.list.newIdea`), at the same corner. Words still break
  between words only, and a word wider than its line still lowers its own
  text's size, as in 0.2.3.

## [0.2.3] - 2026-10-28

At the largest text sizes the board covers no text with its "+" and splits
no word with a hyphen. Nothing changes at the call site or in the public API.

### Fixed

- The round "+" covered the words under it: at the accessibility text sizes
  part of every row passing under it and of "Couldn't load the ideas. Check
  your connection and try again." on a board that cannot load, and at any
  size the end of a long title. It now sits in a band of its own under the
  list, which ends above it: no row, the last one included, no notice of a
  failed load and no empty board ever passes under it, at any text size. It
  is the same button as in 0.2.2 (the system's prominent glass button from
  iOS 26, its prominent bordered one before, at least 44 pt, "Suggest an
  idea", `feedzzie.list.newIdea`), at the same corner.
- Words were cut with a hyphen: at the accessibility text sizes every word
  wider than the line beside the vote ("estadís-ticas", "Statisti-ken",
  "exportie-ren"), and in German iOS also cut words to even out the lines
  ("wer-den"). On the board, and in the texts below that fit their own size,
  lines now break between words only. From iOS 17, when the user's language
  is one of the kit's, the board, an idea's detail, the roadmap and the
  changelog are typeset in no particular language, so that iOS does not cut
  words to even out the lines (any other language keeps the system's
  typesetting). That alone does not keep whole a word wider than its line:
  iOS 26 still cuts it with a hyphen, so only the texts that fit their size
  keep such a word whole. A row whose words do not fit beside the vote puts
  the vote above them and grows, and a word wider than its whole line (in a
  row's title, description or status, an idea's title, description or status
  on its detail, the empty board's, a failed load's, an idea in review's
  notice) lowers the size of its own text only, step by step and never below
  the default size, until it fits on one line: the other texts keep their
  size. Text written without spaces (Chinese, Japanese, Thai) still breaks
  between its characters, and a lowered size keeps the user's line limits: at
  the accessibility sizes titles and descriptions still wrap in full.

### Known limitations

- A single word wider than its whole line at every size, the default one
  included (a very long compound, a URL), still breaks. Its text keeps the
  user's size, as a smaller one would not keep that word whole either, and
  the break stays inside that text: the other texts of the row or the detail
  still lower their own size until their words fit.
- On an idea's detail, in German at the largest accessibility text size, the
  vote and subscribe buttons, which do not fit their size ("Abstim-men"),
  and very long compounds in the title ("Benachrichti-gungsein-stellungen")
  can still break with a hyphen on iOS 26.x.

## [0.2.2] - 2026-10-28

A lost connection no longer ends in "Something went wrong" over an empty
board, and the board looks like Apple's Journal: the system's title that
shrinks on scroll, the status tabs fixed on glass, and a round "+". A call is
sent again once at most. No call site changes; see "Migrating to 0.2.2" in the
README if your app reads `FeedbackListVM.errorMessage`, builds its own
`FeedzzieAPIClient` or UI-tests the board.

### Fixed

- Coming back to the board, the connection was often lost
  (`NSURLErrorNetworkConnectionLost`, -1005) and the board showed "Something
  went wrong — Network error: The network connection was lost." in an alert
  over an empty board, though loading it again showed the ideas. A read (the
  ideas and their numbers, an idea's comments, the review, vote and
  subscription states, the changelog) is now sent once more by itself, after
  0.5–1.5 s, when its connection fails in a way that passes (the connection
  lost, no connection yet, a host not reached; never after a timeout, which
  lands again on a server already slow). A write (sending an idea, voting) is
  never sent again after a lost connection: the server may have received it.
- A call is sent again **once at most**, whatever the cause: one budget for a
  429, a 5xx and a lost connection (`maxRetries` is 1 by default, was 3).
  In 0.2.1 every 429 or 5xx was retried up to three times, writes included,
  at 0.5, 1 and 2 s for every client at once: an idea whose 502 came after
  the server saved it was saved twice, and an outage got four requests per
  call. Now a 429 is sent again (any call: the server did not process it)
  only when its `Retry-After` is 10 s or less, after it plus 0–1 s of jitter;
  longer, or with no `Retry-After`, the call ends in `rateLimited(retryAfter:)`.
  A 5xx sends again only a read, after 0.5–1.5 s (or its `Retry-After` of
  10 s or less); never a write. `Retry-After` is also read as an HTTP date,
  and no wait passes 60 s. A call is two requests at worst, a write one
  (two after a short 429).
- A load of the ideas that still fails never shows an alert. On an empty board
  it says why in place of the rows ("Couldn't load the ideas. Check your
  connection and try again.") with "Try again"; with ideas on screen, they
  stay (in 0.2.1 a failed reload emptied the board) and a discreet notice
  under the tabs says they could not be updated, with "Try again". Alerts are
  only for what the user did: sending an idea, voting.

### Changed

- The board's title is the system's large title, as in Journal: it shrinks
  into the bar on scroll, and from iOS 26 the number of ideas shows under it
  ("12 ideas"; before iOS 26 the "All" tab carries it). The board never draws
  a title of its own, which passed behind the back and sort buttons when the
  board scrolled. The board asks for the large title whatever the screen that
  pushed it uses. That title takes a single line, and one that does not fit
  ends in an ellipsis: give `boardTitle` words that fit on it.
- "Suggest an idea" is a round "+" floating at the bottom trailing corner, as
  in Journal, instead of the wide button: the system's prominent glass button
  from iOS 26, its prominent bordered one before, white on your accent lowered
  until white reads on it, at least 44 pt. VoiceOver reads "Suggest an idea",
  and the board leaves room for it after its last row. It keeps the
  `feedzzie.list.newIdea` identifier.
- The status tabs stay fixed under the bar while the ideas scroll under them,
  each on Liquid Glass from iOS 26 (UIKit's `UIGlassEffect`, as the Hazlo app's
  filter pills: SwiftUI's glass on a row of pills crashed on coming back from a
  sheet) and on a material capsule before, on a band of the bar's material
  that the ideas never show through. The chosen tab is tinted with your
  accent, its name in semibold; every name is in the primary ink. They follow
  the text up to AX2, and a touch and hold shows a name in the Large Content
  Viewer.

### Added

- `FeedbackListVM.loadErrorMessage`, why the ideas could not load, and
  `FeedbackListVM.retryLoad()`, which loads again what failed (the next page
  or the first). `errorMessage` now carries only the failures of what the user
  did.

## [0.2.1] - 2026-10-27

Two fixes to the board of 0.2.0, at the largest text sizes and in dark mode
inside a sheet; nothing else about it changes.

### Fixed

- At the accessibility text sizes "Suggest an idea" grew until it covered a
  quarter of the screen and broke its words ("Idee / + vorschla- / gen" in
  German), hiding the rows behind it. Like the system's own bars, it now
  grows with the text up to xxxLarge and no further, with the "+" and its
  title on one line (a title too long for the screen shrinks, never below
  70%, instead of wrapping), and a touch and hold on it shows its title in
  the Large Content Viewer. Below the accessibility sizes it is as it was.
- In dark mode, inside a sheet, the votes not cast and the status tabs not
  chosen had no visible fill: their #1C1C1E was the sheet's own background.
  They now sit on the system's translucent fill (`secondarySystemFill` in
  light, `tertiarySystemFill` in dark), which shows on the screen and on a
  sheet alike: #323235 on a sheet's #1C1C1E, and as before on the screen
  (#E9E9EB on white, #1C1C1E on black). The primary ink reads at 7:1 or more
  on it in every case, Increase Contrast included.

## [0.2.0] - 2026-10-27

The board is a screen of your app, not a sheet: you push it from your own
navigation and the system's back button closes it. Its statuses are tabs with
their numbers, the order is a menu in the bar, and "Suggest an idea" sits at
the bottom, within the thumb's reach. To move from 0.1.x, see "Migrating to
0.2.0" in the README.

### Changed

- Push `FeedbackListView` onto your app's own `NavigationStack` (for instance
  from its About screen); the system's back button closes it, and the board
  has no close button of its own. `FeedbackScreen`, `RoadmapScreen` and
  `ChangelogScreen` still present the board, roadmap and changelog modally
  for a host with no stack to push onto: they now close from a "Done" button
  in words on every iOS version (no ✕ from iOS 26), and a swipe down no longer
  closes `FeedbackScreen`.
- The status filter is a row of tabs under the board's title: "All", "Open",
  "Planned", "In progress" and "Shipped", each with its number of ideas
  ("Open (5)") from the server's new `counts`. Ideas in any other status
  (under consideration, closed, unlikely to build, or one this SDK does not
  know yet) show only under "All", with their label. The tabs stay under the
  bar while the ideas scroll. A server that sends no `counts` gets the same
  tabs with no numbers, and nothing more is asked of it. The filter menu in
  the bar is gone.
- The order is a discreet menu at the bar's trailing edge: "Most voted" (the
  default, the server's own order) or "Most recent" (`sort=recent`). "Show
  hidden ideas" moved there from the filter menu.
- "Suggest an idea" is a wide button at the bottom of the board, above the
  branding footer, in place of the bar's "+". Its accessibility identifier is
  still `feedzzie.list.newIdea`. The empty board no longer has a button of its
  own; an empty status tab says "No ideas here yet."
- Rows: the vote sits on the left with its number, on a quiet fill before the
  user votes and filled with your accent, lowered until white reads on it,
  once they do; VoiceOver reads it as selected. Then the title, two lines of
  description and the status, and the list's chevron. An idea the user sent
  that awaits review shows on top of "All" with a dashed "Yours" in place of
  the vote and an "In review" label.
- Status labels carry their own ink on their own fill, readable at 4.5:1 in
  light and in dark whatever your accent, at footnote size.
- The idea detail: the status sits above a larger title, and the vote is a
  wide button that says what it does and how many voted ("Vote · 43 votes",
  "Voted · 43 votes"), with "Tap again to remove your vote." under it while a
  vote can be removed. A vote cast there is the board's, and its row shows it
  on return; a detail opened on its own (a deep link, the roadmap) asks
  whether the user voted. "Report" and "Block author" moved from under the
  idea to a "…" menu in the bar, with the same confirmation and behaviour.
- The new-idea sheet says "Cancel" and "Submit" in words on every iOS
  version (no ✓ and ✕ from iOS 26); "Submit" is white on your accent, lowered
  until white reads on it. While it holds text a swipe down still does not
  close it, and dragging the form now puts the keyboard away.
- Spanish: "In progress" and "Shipped" read "En curso" and "Hecha", as in the
  approved design. German: "Under consideration" reads "In Überlegung", so it
  no longer matches "In review" ("In Prüfung"). The vote count follows the
  plural rules of English, Spanish, Portuguese, German and Ukrainian ("1
  vote"), as it already did in the other five languages.

### Added

- `IdeaStatus.planned`, which used to decode as `IdeaStatus.unknown`, with
  its label in the SDK's ten languages, and `IdeaStatus.flow`, the statuses of
  the board's tabs.
- `IdeasResponse.counts` (`IdeaCounts`: `all` and `count(for:)` each status),
  decoded from `counts` on `GET /api/widget/ideas`.
- `IdeaSort` (`top`, `recent`), the `sort:` parameter of
  `FeedzzieAPIClient.ideas(page:perPage:status:sort:)`, and
  `FeedbackListVM.sort`, `setSort(_:)` and `counts`.
- Every new text is in the SDK's ten languages.
- The Example app opens the board pushed from an About screen, serves `counts`
  and `sort` from its mock, and has UI tests (`FeedzzieExampleUITests`) for the
  board, the tabs, the order, the detail and both sheets.

### Fixed

- A status tab chosen while the board was still loading showed the ideas of
  the load before it; that load's pages are now dropped.
- An idea sent while another status tab was open joined that tab's rows; it
  now joins only "All" and its own status, and both counts go up by one.
- A board load cancelled before it ended (opening an idea while the board was
  still reloading) emptied the board and showed an error; it now leaves the
  board as it was, with no error.

## [0.1.5] - 2026-10-27

A new idea no longer vanishes from the board of whoever sent it while your
team reviews it.

### Added

- On a board that reviews each idea before it is public, sending an idea shows
  a notice on top of the board, "Got your idea. We'll publish it once we've
  reviewed it.", in the SDK's ten languages, and the idea stays on top of the
  board of whoever sent it, on their device only, with an "In review" label:
  no votes, no detail, no actions. While a status filter is on, the ideas in
  review do not show.
- Each time the board opens, it asks the server how the review of its ideas
  in review stands (`GET /api/widget/ideas/status`, the 20 most recent): an
  approved idea leaves "In review" for its place on the board, and a rejected,
  deleted or private one leaves it for good. A failed request changes nothing
  and shows no error. An idea also leaves "In review" when a page of the board
  lists it.
- After 90 days an idea leaves "In review" anyway, whatever the server says:
  a safety net, for instance for ideas beyond the 20 most recent, which are
  never asked about.
- `FeedzzieAPIClient.postIdea(title:description:anonymousId:email:)` returns
  the created idea with the server's `pending` flag (`PostedIdea`), as
  `postComment` does; `createIdea` still returns the idea alone.
  `FeedzzieAPIClient.reviewStatus(ideaIds:)` returns how the review of up to
  20 ideas stands (`IdeaReviewStatus`: `approved`, `pending` or `gone`).
  `FeedbackListVM` gains `pendingIdeas` (`[PendingIdea]`) and `pendingNotice`.
- The ideas in review stay on the device, in the SDK's own `UserDefaults`
  suite (`com.feedzzie.sdk`): their identifier, title, description and the
  date they were sent. Only their identifiers go to your Feedzzie backend, to
  ask how their review stands; the answer carries nothing else about them.
- A server that sends no `pending` flag on a new idea gets what 0.1.4 did: the
  idea goes on top of the board at once.

## [0.1.4] - 2026-10-26

What Apple's guideline 1.2 asks of a board of user-generated ideas, without
changing the board: everyone's ideas still show, people vote, and your team
reviews each idea before it is public.

### Added

- `Feedzzie.config.requiresRulesAcceptance`: when `true`, the new-idea form
  shows the board's rules (zero tolerance for objectionable content and
  abusive users, no personal information, every idea reviewed before it is
  public, removal and blocking) with a switch, "I agree to the board rules".
  "Submit" stays disabled until it is on. Once an idea is sent, the agreement
  is kept on the device with the rules' version and the form shows only the
  rules; a new version asks again. The text comes in the SDK's ten languages,
  with no minimum age and no link. `false` (the default) leaves the form as it
  was.
- "Block author", next to "Report" on an idea's detail and in the board row's
  context menu, when the server sends who wrote the idea: `Idea.authorRef`
  (`author_ref`, an opaque reference, never the anonymous id). After a
  confirmation ("Block whoever sent this idea?"), every idea of that author,
  the team's included, stops showing on this device and the detail closes. It
  never shows on the ideas this device sent. A server that sends no
  `author_ref` gets no "Block author", and nothing changes.
- "Show hidden ideas" in the board's filter menu, while anything is reported or
  blocked: it shows everything again.

### Changed

- "Report" hides the idea on this device at once and closes its detail; the
  board and the roadmap stop showing it. When the device can send mail from
  the Mail app, the mail opens as in 0.1.3. When it cannot, an alert gives the
  support address and the idea's identifier, with "Copy address", "Open email
  app" and "OK". The SDK no longer decides from whether a `mailto:` link
  opened: with the Mail app installed and no account in it, the link opened
  Mail's account setup and the report never reached you.
- Reported ideas, blocked authors, the ideas this device sent and the
  agreement to the rules stay on the device, in the SDK's own `UserDefaults`
  suite (`com.feedzzie.sdk`).

## [0.1.3] - 2026-10-22

### Added

- `Feedzzie.config.supportEmail`: with your app's support address set, each
  idea offers a discreet "Report" under the idea on its detail screen (Apple's
  guideline 1.2). It opens a mail to that address in the user's mail app (a
  `mailto:` link), with the idea's title and identifier and your app's name
  already written, in the user's language; on a device with no mail app, an
  alert gives the address instead. The board itself does not change: nothing
  is hidden or flagged. Left `nil` (the default), or blank, there is no
  "Report".

### Fixed

- White text on the accent always reads: a vote the user has cast, the empty
  board's "Submit an idea" and, from iOS 26, the submit sheet's ✓ draw white on
  the accent with its lightness lowered, hue and chroma kept, until white
  reaches 4.5:1 on it, or 7:1 with Increase Contrast, in light and in dark. An
  accent that is light in dark mode, like a text colour, left white at
  3.0–3.75:1 there and at 2.2:1 with Increase Contrast. An accent white already
  reads on is drawn exactly as before; the default indigo (4.47:1 under white)
  is a shade darker in all three places.
- On an idea's detail screen, the subscribe button keeps its own accessibility
  identifier (`feedzzie.detail.subscribeButton`), as "Report" does
  (`feedzzie.detail.report`), so UI tests find them: the header's identifier
  (`feedzzie.detail.header`) used to replace it.

## [0.1.2] - 2026-10-22

### Fixed

- A title too wide for the navigation bar's large title is no longer cut
  ("Vorschläge und Road…" on a 402 pt iPhone). When the title does not fit on
  the large title's single line in the screen's real width, at any text size
  and with Bold Text, the board shows it as the heading at the top of the
  content, which wraps, as it already did at the accessibility text sizes, and
  the bar shows no title. The width is measured against the widest system
  margin (20 pt a side), so a title that fits with room to spare keeps the
  large title, while one that would fit by only a few points (a 371 pt title on
  a 402 pt iPhone) also becomes the heading and nothing is ever cut. The
  roadmap and the changelog follow the same rule. `boardTitle` is unchanged.
- The `pending_review` status, a new idea waiting for moderation, is labelled in
  the user's language ("Pendiente de revisión", "Wartet auf Freigabe", …) in all
  ten languages instead of "Pending Review" in English.
- The "Powered by Feedzzie" footer pinned under the board and the roadmap is an
  opaque bar, so the rows that scroll under it no longer show through its text.

## [0.1.1] - 2026-10-21

### Added

- `Feedzzie.config.boardTitle`: the board's title in your app's own words and
  language (for example "Suggestions & roadmap"). It titles `FeedbackListView`,
  `FeedbackScreen` and `makeFeedbackViewController()`. Left `nil` (the default),
  or blank, the board keeps the SDK's localized "Feedback".

### Changed

- At the accessibility text sizes (AX1–AX5) idea titles and descriptions wrap in
  full on the board, the roadmap and the idea detail instead of ending in an
  ellipsis, and so do topics, roadmap column titles, comment counts and the
  changelog's labels. The board row's status badge and topic stack when they no
  longer fit on one line, and a comment's time moves under its author.
- At the accessibility text sizes the board, the roadmap and the changelog show
  their title as a heading at the top of the content, which wraps, instead of
  the navigation bar's large title, which was cut after a word or two
  ("Suggestion…"); there the bar shows no title.
- At the accessibility text sizes the "Powered by Feedzzie" footer moves to the
  end of the content — the board's last row, the end of the roadmap, the bottom
  of a loading or empty state — instead of staying pinned over the list, where
  its larger text covered the last rows. Below those sizes it stays pinned at
  the bottom as before.
- Loading and empty states scroll, so large text no longer cuts the empty
  state's message and button.
- The roadmap board on iOS also scrolls vertically: a column taller than the
  screen (many ideas, or large text) scrolls down instead of squeezing its
  cards' text.
- The SDK's sheets use the system bar buttons from iOS 26: the new-idea form
  confirms with ✓ and cancels with ✕, and `FeedbackScreen`, `RoadmapScreen` and
  `ChangelogScreen` close with ✕. VoiceOver still reads "Submit", "Cancel" and
  "Done". Before iOS 26 they stay text buttons.

### Fixed

- With `Feedzzie.config.commentSection = .hide`, the idea detail no longer shows
  a comment count ("0 comments") or its icon.

## [0.1.0] - 2026-10-21

First tagged release: the feedback board, roadmap and idea detail (SwiftUI, plus
UIKit view controllers), votes and threaded comments, theming and white-label
options, analytics events, a Keychain-backed anonymous identity, a privacy
manifest, and ten languages. The closed loop ("you asked, we built") ships
hidden by default.
