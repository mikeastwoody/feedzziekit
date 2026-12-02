import SwiftUI

// "Notifications" (FeedzzieKit 0.4.0, redesigned on 2026-11-26): the changes
// of the ideas the person sent or voted on, in a screen of their own that the
// board's bell pushes, as the notification centers of apps keep them. Each
// is unread until the person taps it, swipes it as read or marks all as read;
// opening the screen marks nothing. Native controls throughout: a List in
// sections, swipe actions, the bar's own button and title.

// MARK: - The bell

/// The board's bell in the bar, which pushes "Notifications": VoiceOver says
/// "Notifications" and, while some are unread, "3 unread".
///
/// From iOS 26 it is the bar's own button with the bar's own badge
/// (``View/badge(_:)`` on the item), drawn by the system outside the
/// button's glass and never cut. Before, the bar has no badge for its
/// buttons, and the label draws its own inside its bounds
/// (``FZNotificationsBellLabel``).
@available(iOS 16, macOS 13, *)
struct FZNotificationsBellItem: ToolbarContent {
    let unread: Int
    let tint: Color
    let placement: ToolbarItemPlacement
    let isModernOS: Bool
    let open: () -> Void

    var body: some ToolbarContent {
        if isModernOS {
            ToolbarItem(placement: placement) {
                Button(action: open) {
                    Label(FZNotificationsBell.label, systemImage: "bell")
                }
                .accessibilityValue(FZNotificationsBell.value(unread: unread))
                .accessibilityIdentifier("feedzzie.list.notifications")
                .badge(unread)
            }
        } else {
            ToolbarItem(placement: placement) {
                Button(action: open) {
                    FZNotificationsBellLabel(unread: unread, tint: tint)
                }
                .accessibilityLabel(FZNotificationsBell.label)
                .accessibilityValue(FZNotificationsBell.value(unread: unread))
                .accessibilityIdentifier("feedzzie.list.notifications")
            }
        }
    }
}

/// The bell of the board's bar before iOS 26: the bell in the accent with the
/// number of unread notifications on a red badge at its top trailing corner.
///
/// A bar button draws its label only inside its own bounds, so a badge
/// overlaid past the bell's edge was cut by the bar (the closed loop's hidden
/// bell put its number beside the bell for that reason). Here the label
/// itself makes room for the badge: with unread notifications it grows by
/// the badge's overhang at its top and trailing edges, and the badge sits in
/// that corner, inside the label. From iOS 26 the bar draws a badge of its
/// own on the item (``View/badge(_:)``), and this view is not used.
@available(iOS 16, macOS 13, *)
struct FZNotificationsBellLabel: View {
    let unread: Int
    let tint: Color

    @ScaledMetric(relativeTo: .body) private var overhang: CGFloat = 7

    var body: some View {
        Image(systemName: "bell")
            .foregroundStyle(tint)
            .padding(.top, unread > 0 ? overhang : 0)
            .padding(.trailing, unread > 0 ? overhang : 0)
            .overlay(alignment: .topTrailing) {
                if unread > 0 {
                    FZUnreadBadge(count: unread)
                }
            }
    }
}

/// The red badge with a number of unread notifications, 99 at most ("99+"):
/// white on red lowered until white reads on it (``FZFilledInk``).
@available(iOS 16, macOS 13, *)
struct FZUnreadBadge: View {
    let count: Int

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    static func text(_ count: Int) -> String {
        count > 99 ? "99+" : "\(count)"
    }

    var body: some View {
        Text(Self.text(count))
            .font(.caption2.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(FZFilledInk.ink)
            .padding(.horizontal, 4)
            .frame(minWidth: 16, minHeight: 16)
            .background(Capsule().fill(FZFilledInk.fill(.red, scheme: colorScheme, contrast: colorSchemeContrast)))
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// The words VoiceOver says of the bell: "Notifications", with "3 unread"
/// as its value while some are unread.
enum FZNotificationsBell {
    static var label: String {
        FZStrings.string("feedzzie.notifications.title")
    }

    static func value(unread: Int) -> String {
        unread > 0 ? FZStrings.format("feedzzie.notifications.unreadCount", unread) : ""
    }
}

// MARK: - The screen

/// "Notifications": the board's notifications in two groups, "New" (unread,
/// each with a dot in the accent) and "Earlier" (read), newest first, under a
/// large title, with "Mark all as read" in the bar.
///
/// Each row shows the idea's title, the status it moved to on the board's own
/// status badge, "Your idea" or "You voted", and when the change was found. A
/// tap marks it read and opens the idea; its swipe action marks it read, or
/// unread again. With none it says what will show here. At the accessibility
/// text sizes the badge and its words stack under the title, nothing is cut,
/// and "Mark all as read" keeps only its icon, with its words for VoiceOver.
@available(iOS 16, macOS 13, *)
struct FZNotificationsView: View {
    @ObservedObject var board: FeedbackListVM
    let tint: Color
    /// The time the rows' "2 h ago" counts from; tests pass their own.
    var now: () -> Date = Date.init

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The idea a tapped row opened, while its detail is shown.
    @State private var openedIdeaID: String?

    private var unread: [FZIdeaNotification] { board.notifications.filter { !$0.isRead } }
    private var read: [FZIdeaNotification] { board.notifications.filter(\.isRead) }

    var body: some View {
        let date = now()
        List {
            if !unread.isEmpty {
                Section {
                    rows(unread, now: date)
                } header: {
                    header("feedzzie.notifications.new")
                } footer: {
                    if read.isEmpty { footer }
                }
            }
            if !read.isEmpty {
                Section {
                    rows(read, now: date)
                } header: {
                    header("feedzzie.notifications.earlier")
                } footer: {
                    footer
                }
            }
        }
        // On the list itself: on a modifier around the list and the empty
        // state's overlay it named the empty state too, over its own.
        .accessibilityIdentifier("feedzzie.notifications")
        .modifier(FZNotificationsListStyle())
        .headerProminence(.increased)
        .overlay {
            if board.notifications.isEmpty {
                FZNotificationsEmptyState(tint: tint)
            }
        }
        // Pushed from this screen's own state, not a link in a row: a row
        // tapped is read at once and moves to "Earlier", and a link that
        // leaves its place in a list closes the screen it pushed.
        .navigationDestination(isPresented: isShowingIdea) {
            openedIdea
        }
        .feedzzieFontDesign(Feedzzie.theme.fontDesign)
        .feedzzieNoHyphenation()
        .navigationTitle(FZStrings.string("feedzzie.notifications.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .toolbar {
            if !board.notifications.isEmpty {
                ToolbarItem(placement: Self.trailing) { markAllButton }
            }
        }
        .tint(tint)
    }

    private static var trailing: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .automatic
        #endif
    }

    private func header(_ key: String) -> some View {
        Text(FZStrings.string(key))
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)
    }

    // "Read ones are kept on this device for 30 days."
    private var footer: some View {
        Text(FZStrings.string("feedzzie.notifications.footer"))
            .foregroundStyle(FZPalette.secondaryInk)
            .accessibilityIdentifier("feedzzie.notifications.footer")
    }

    private func rows(_ notifications: [FZIdeaNotification], now: Date) -> some View {
        ForEach(notifications) { notification in
            row(notification, now: now)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    swipeAction(notification)
                }
        }
    }

    // A tap marks the row read and opens its idea, with the list's own
    // disclosure chevron, when this session has read the idea, as it has
    // after the board's first load; before, a tap only marks it read.
    private func row(_ notification: FZIdeaNotification, now: Date) -> some View {
        let opens = board.idea(for: notification) != nil
        return Button {
            board.markNotificationRead(notification)
            if opens { openedIdeaID = notification.ideaID }
        } label: {
            HStack(spacing: 8) {
                FZNotificationRow(notification: notification, tint: tint, now: now)
                if opens {
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            // The label color, not the button's accent: in a list a button
            // draws its label in the tint, and the titles read as links.
            .foregroundStyle(Color.primary)
            .contentShape(Rectangle())
        }
    }

    private var isShowingIdea: Binding<Bool> {
        Binding(
            get: { openedIdeaID != nil },
            set: { if !$0 { openedIdeaID = nil } }
        )
    }

    @ViewBuilder
    private var openedIdea: some View {
        if let id = openedIdeaID, let idea = board.idea(id: id) {
            Feedzzie.IdeaDetailView(idea: idea, board: board)
        }
    }

    // "Read" on an unread row, "Unread" on a read one: white on the accent
    // lowered until white reads on it.
    @ViewBuilder
    private func swipeAction(_ notification: FZIdeaNotification) -> some View {
        let fill = FZFilledInk.fill(tint, scheme: colorScheme, contrast: colorSchemeContrast)
        if notification.isRead {
            Button {
                withAnimation { board.markNotificationUnread(notification) }
            } label: {
                Label(FZStrings.string("feedzzie.notifications.markUnread"), systemImage: "envelope.badge")
            }
            .tint(fill)
        } else {
            Button {
                withAnimation { board.markNotificationRead(notification) }
            } label: {
                Label(FZStrings.string("feedzzie.notifications.markRead"), systemImage: "envelope.open")
            }
            .tint(fill)
        }
    }

    // Its words in the bar, in the primary ink as the SDK's other text bar
    // buttons (the accent measured 3.5:1 on the dark glass); at the
    // accessibility text sizes its icon alone, with the words for VoiceOver.
    // A label with both came out as the icon alone in the bar from iOS 26.
    private var markAllButton: some View {
        let title = FZStrings.string("feedzzie.notifications.markAllRead")
        return Button {
            withAnimation { board.markAllNotificationsRead() }
        } label: {
            if dynamicTypeSize.isAccessibilitySize {
                Image(systemName: "checkmark.circle")
            } else {
                Text(title)
            }
        }
        .tint(.primary)
        .disabled(unread.isEmpty)
        .accessibilityLabel(title)
        .accessibilityIdentifier("feedzzie.notifications.markAll")
    }
}

/// The grouped list of the system's settings and notification screens on
/// iOS; the inset list on macOS, which has no grouped one.
private struct FZNotificationsListStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content.listStyle(.insetGrouped)
        #else
        content.listStyle(.inset)
        #endif
    }
}

// MARK: - A row

/// One notification: the unread dot in the accent (its room kept when read,
/// so every title starts at the same place), the idea's title, semibold while
/// unread, and under it the status badge with "Your idea · 2 h ago".
///
/// The status shows even while ``FeedzzieConfig/statusBadge`` hides the
/// board's badges: it is the news. No word is split: the badge and the words
/// beside it stack when they do not fit on one line, and a word wider than
/// the row lowers the size of its own text (``View/feedzzieWholeWords(_:)``).
/// VoiceOver reads it as one element: "Unread, Dark mode, Shipped, Your
/// idea, 2 hours ago".
@available(iOS 16, macOS 13, *)
struct FZNotificationRow: View {
    let notification: FZIdeaNotification
    let tint: Color
    let now: Date

    private static let metaFont = Font.subheadline
    private static let titleFont = Font.body.weight(.semibold)

    /// "Your idea" or "You voted".
    private var whose: String {
        FZStrings.string(notification.isOwn ? "feedzzie.ideaUpdates.own" : "feedzzie.ideaUpdates.voted")
    }

    private var time: String {
        FZNotificationTime.text(notification.date, now: now)
    }

    var body: some View {
        let meta = "\(whose) · \(time)"
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            // The dot grows with the text up to XXXL, then stays.
            Image(systemName: "circle.fill")
                .font(.caption2)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(tint)
                .opacity(notification.isRead ? 0 : 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(notification.title)
                    .font(notification.isRead ? .body : Self.titleFont)
                    .foregroundStyle(Color.primary)
                    .feedzzieLineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .feedzzieWholeWords([FZWordsRun(text: notification.title, font: Self.titleFont)])
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { details(meta) }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 4) { details(meta) }
                }
                .feedzzieWholeWords([
                    StatusBadge.wordsRun(for: notification.status),
                    FZWordsRun(text: meta, font: Self.metaFont),
                ])
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier("feedzzie.notifications.row")
    }

    @ViewBuilder
    private func details(_ meta: String) -> some View {
        StatusBadge(notification.status)
        // Its whole height: at the accessibility sizes, inside the row's
        // `ViewThatFits`, it was cut to one line with an ellipsis.
        Text(meta)
            .font(Self.metaFont)
            .foregroundStyle(FZPalette.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if !notification.isRead {
            parts.append(FZStrings.string("feedzzie.notifications.unread"))
        }
        parts += [notification.title, StatusBadge.label(for: notification.status), whose, FZNotificationTime.spokenText(notification.date, now: now)]
        return parts.joined(separator: ", ")
    }
}

/// When a change was found, as the row says it: "now", "2 h ago",
/// "yesterday", "3 days ago" within a week, then the day ("Nov 12", with the
/// year when it is not this one), in the person's language.
enum FZNotificationTime {
    static func text(
        _ date: Date,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        relative(date, now: now, calendar: calendar, locale: locale, units: .short)
    }

    /// The same moment in full words, for VoiceOver: "2 hours ago".
    static func spokenText(
        _ date: Date,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        relative(date, now: now, calendar: calendar, locale: locale, units: .full)
    }

    private static func relative(
        _ date: Date,
        now: Date,
        calendar: Calendar,
        locale: Locale,
        units: RelativeDateTimeFormatter.UnitsStyle
    ) -> String {
        let elapsed = now.timeIntervalSince(date)
        guard elapsed < 7 * 24 * 60 * 60 else {
            return FZSavedCopyNotice.day(date, now: now, calendar: calendar, locale: locale)
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = units
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }
}

// MARK: - Empty

/// "No notifications": the bell in the accent on a soft round of it, and what
/// will show here.
@available(iOS 16, macOS 13, *)
struct FZNotificationsEmptyState: View {
    let tint: Color

    @ScaledMetric(relativeTo: .largeTitle) private var circle: CGFloat = 72

    var body: some View {
        let title = FZStrings.string("feedzzie.notifications.empty.title")
        let message = FZStrings.string("feedzzie.notifications.empty.message")
        VStack(spacing: 12) {
            Image(systemName: "bell")
                .font(.largeTitle)
                .foregroundStyle(tint)
                .frame(width: circle, height: circle)
                .background(Circle().fill(tint.opacity(0.15)))
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(.bold))
                .feedzzieWholeWords([FZWordsRun(text: title, font: .title3.weight(.bold))])
            Text(message)
                .font(.body)
                .foregroundStyle(FZPalette.secondaryInk)
                .feedzzieWholeWords([FZWordsRun(text: message, font: .body)])
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("feedzzie.notifications.empty")
    }
}
