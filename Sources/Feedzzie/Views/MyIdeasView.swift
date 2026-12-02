import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// "My ideas": what this device sent, with how each idea stands, pushed from
/// the board's bar (``Feedzzie/FeedbackListView``).
///
/// Under a line that says what it lists ("What you sent from this iPhone,
/// including what's still waiting for review."), one card of rows, newest
/// first: the title, then when it was sent and "In review", "Published · 58
/// votes" and the board's status ("Open"), "Not published" and why, or, for an
/// idea the team merged into another, "Merged into “Dark mode”" and "Merged":
/// that row alone opens, on the idea it was merged into. On top,
/// the ideas that got no answer when they were sent: "Saved today" and
/// "Waiting to send", or, refused when they were sent again, "Not sent" and
/// "The board didn't accept it". With nothing sent, a dashed box says so.
///
/// It shows the record at once and then asks the server how each idea stands
/// (``MyIdeasVM``); a load that fails keeps the rows with a short notice and
/// "Try again", never an alert. Opening the screen or pulling to refresh
/// within the wait after its last load (ten seconds for every 20 ideas asked
/// about) sends nothing.
///
/// Internal for now: the board is its only entry point.
@available(iOS 16, macOS 13, *)
struct FZMyIdeasView: View {
    @StateObject private var viewModel: MyIdeasVM

    /// The screen pushed from `board`, whose votes an idea opened from it
    /// shows and casts.
    init(board: FeedbackListVM? = nil) {
        _viewModel = StateObject(wrappedValue: MyIdeasVM(board: board))
    }

    init(viewModel: @autoclosure @escaping () -> MyIdeasVM) {
        _viewModel = StateObject(wrappedValue: viewModel())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                intro
                if viewModel.loadFailed {
                    FZMyIdeasLoadNotice {
                        Task { await viewModel.load() }
                    }
                }
                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(FZMyIdeasSurface.page.ignoresSafeArea())
        // In its own task, as on the board: a pull whose load outlasts it
        // does not cancel the load.
        .refreshable { await Task { await viewModel.load() }.value }
        .feedzzieFontDesign(Feedzzie.theme.fontDesign)
        .feedzzieNoHyphenation()
        .feedzzieBarTitle(FZStrings.string("feedzzie.myIdeas.title"), subtitle: nil)
        .task { await Task { await viewModel.load() }.value }
        // Pushed from the screen's own state, as "Notifications" opens an
        // idea: a load that reorders the rows does not close it.
        .navigationDestination(isPresented: isShowingIdea) {
            openedIdea
        }
    }

    private var isShowingIdea: Binding<Bool> {
        Binding(
            get: { viewModel.openedIdea != nil },
            set: { if !$0 { viewModel.openedIdea = nil } }
        )
    }

    @ViewBuilder
    private var openedIdea: some View {
        if let idea = viewModel.openedIdea {
            if let board = viewModel.board {
                Feedzzie.IdeaDetailView(idea: idea, board: board)
            } else {
                Feedzzie.IdeaDetailView(idea: idea)
            }
        }
    }

    // "What you sent from this iPhone, …": the device's own name.
    private var intro: some View {
        let text = FZStrings.string(Self.introKey)
        return Text(text)
            .font(.subheadline)
            .foregroundStyle(FZPalette.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
            .feedzzieWholeWords([FZWordsRun(text: text, font: .subheadline)])
            .accessibilityIdentifier("feedzzie.myIdeas.intro")
    }

    /// The intro's key for the kind of device the app runs on.
    @MainActor
    static var introKey: String {
        #if os(iOS)
        switch UIDevice.current.userInterfaceIdiom {
        case .phone: return "feedzzie.myIdeas.intro.phone"
        case .pad: return "feedzzie.myIdeas.intro.pad"
        default: return "feedzzie.myIdeas.intro.device"
        }
        #else
        return "feedzzie.myIdeas.intro.device"
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if !viewModel.ideas.isEmpty || !viewModel.unsentIdeas.isEmpty {
            card
        } else if viewModel.showsEmptyState {
            FZMyIdeasEmptyState()
        } else if viewModel.showsSpinner {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 120)
                .accessibilityIdentifier("feedzzie.myIdeas.loading")
        }
    }

    // One card, the rows parted by the system's separator across the whole
    // card, as the design draws it.
    private var card: some View {
        VStack(spacing: 0) {
            ForEach(viewModel.unsentIdeas) { idea in
                if idea.id != viewModel.unsentIdeas.first?.id {
                    Divider()
                }
                FZMyIdeaRow(unsent: idea)
            }
            ForEach(Array(viewModel.ideas.enumerated()), id: \.element.id) { index, idea in
                if index > 0 || !viewModel.unsentIdeas.isEmpty {
                    Divider()
                }
                row(idea)
            }
        }
        .background(FZMyIdeasSurface.card, in: FZMyIdeasSurface.shape)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedzzie.myIdeas.list")
    }

    // A merged idea whose main idea a read listed opens it, with the list's
    // disclosure chevron; every other row only says how its idea stands.
    @ViewBuilder
    private func row(_ idea: SentIdea) -> some View {
        if viewModel.ideaOpened(by: idea) != nil {
            Button {
                viewModel.open(idea)
            } label: {
                FZMyIdeaRow(idea: idea, opens: true)
                    // The label color, not the button's accent.
                    .foregroundStyle(Color.primary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            FZMyIdeaRow(idea: idea)
        }
    }
}

// MARK: - Row

/// One idea this device sent: its title in full, what the row says under it
/// (``FZMyIdeaLabel``) and its label, at the trailing edge; at the
/// accessibility text sizes the label goes under the texts instead of
/// squeezing them. Only a merged idea's row opens (on the idea it was merged
/// into), with a disclosure chevron at its trailing edge; the others only say
/// how the idea stands. An idea that got no answer when it was sent has a row
/// of its own kind, on top: waiting to send, or not sent.
@available(iOS 16, macOS 13, *)
struct FZMyIdeaRow: View {
    let title: String
    let label: FZMyIdeaLabel
    let identifier: String
    /// Whether the row opens an idea, and shows the chevron that says so.
    var opens = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The row of `idea`, sent from this device; `opens` when a tap opens
    /// the idea it was merged into.
    init(idea: SentIdea, opens: Bool = false) {
        title = idea.title ?? ""
        label = FZMyIdeaLabel.label(for: idea)
        identifier = opens ? "feedzzie.myIdeas.mergedRow" : "feedzzie.myIdeas.row"
        self.opens = opens
    }

    /// The row of `idea`, waiting to be sent or refused when it was.
    init(unsent idea: FZUnsentIdea) {
        title = idea.title
        label = FZMyIdeaLabel.label(forUnsent: idea)
        identifier = "feedzzie.myIdeas.unsentRow"
    }

    var body: some View {
        HStack(spacing: 8) {
            content
            if opens {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private var content: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    texts(label)
                    if let badge = label.badge {
                        badgeView(badge)
                            .feedzzieWholeWords([Self.wordsRun(of: badge)])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    texts(label)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let badge = label.badge {
                        badgeView(badge)
                            .fixedSize()
                    }
                }
            }
        }
    }

    // Each text as wide as the column. iOS's standard line breaking still
    // keeps a last line from holding one word alone, so a title can wrap a
    // word earlier than the design's browser drawing does ("Plantillas para
    // empezar / más rápido").
    private func texts(_ label: FZMyIdeaLabel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .feedzzieWholeWords([FZWordsRun(text: title, font: .headline)])
            if let detail = label.detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(FZPalette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .feedzzieWholeWords([FZWordsRun(text: detail, font: .footnote)])
            }
        }
    }

    // At the accessibility sizes a label wider than its line lowers its own
    // size until its words fit; below them it keeps one line beside the
    // texts.
    @ViewBuilder
    private func badgeView(_ badge: FZMyIdeaLabel.Badge) -> some View {
        switch badge {
        case .inReview: FZInReviewLabel(showsIcon: false)
        case .status(let status): StatusBadge(status)
        case .notPublished: FZNotPublishedLabel()
        case .merged: FZMyIdeasTextLabel.merged
        case .unsent: FZMyIdeasTextLabel.unsent
        case .notSent: FZMyIdeasTextLabel.notSent
        }
    }

    /// The label's words in its font, with its margins.
    @MainActor
    static func wordsRun(of badge: FZMyIdeaLabel.Badge) -> FZWordsRun {
        switch badge {
        case .inReview: FZInReviewLabel.wordsRun(showsIcon: false)
        case .status(let status): StatusBadge.wordsRun(for: status)
        case .notPublished: FZNotPublishedLabel.wordsRun
        case .merged: FZMyIdeasTextLabel.merged.wordsRun
        case .unsent: FZMyIdeasTextLabel.unsent.wordsRun
        case .notSent: FZMyIdeasTextLabel.notSent.wordsRun
        }
    }
}

/// A label of "My ideas" in words on its own colours: "Waiting to send" on
/// the colours of an idea in review (``FZPalette/inReview``), "Not sent" on
/// those of one not published (``FZPalette/notPublished``), "Merged" on
/// those of the board's "Open" (``FZPalette/merged``), so it never reads as
/// "Not published". All read in light and dark, whatever the host's accent.
@available(iOS 16, macOS 13, *)
struct FZMyIdeasTextLabel: View {
    let key: String
    let colors: FZPalette.LabelColors
    let identifier: String

    /// "Waiting to send".
    static var unsent: FZMyIdeasTextLabel {
        FZMyIdeasTextLabel(key: "feedzzie.myIdeas.unsent", colors: FZPalette.inReview, identifier: "feedzzie.myIdeas.unsent")
    }
    /// "Merged".
    static var merged: FZMyIdeasTextLabel {
        FZMyIdeasTextLabel(key: "feedzzie.myIdeas.merged", colors: FZPalette.merged, identifier: "feedzzie.myIdeas.merged")
    }
    /// "Not sent".
    static var notSent: FZMyIdeasTextLabel {
        FZMyIdeasTextLabel(key: "feedzzie.myIdeas.notSent", colors: FZPalette.notPublished, identifier: "feedzzie.myIdeas.notSent")
    }

    var body: some View {
        Text(FZStrings.string(key))
            .font(Self.font)
            .foregroundStyle(colors.ink)
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.vertical, 3)
            .background(
                colors.fill,
                in: RoundedRectangle(cornerRadius: Feedzzie.theme.cornerRadius, style: .continuous)
            )
            .accessibilityIdentifier(identifier)
    }

    private static let font = Font.footnote.weight(.semibold)
    private static let horizontalPadding: CGFloat = 10

    /// The label in its font, with its margins, for measuring its widest
    /// word (``View/feedzzieWholeWords(_:)``).
    var wordsRun: FZWordsRun {
        FZWordsRun(text: FZStrings.string(key), font: Self.font, padding: Self.horizontalPadding)
    }
}

/// "Not published", on its own grey (``FZPalette/notPublished``): legible in
/// light and dark, whatever the host's accent.
@available(iOS 16, macOS 13, *)
struct FZNotPublishedLabel: View {
    var body: some View {
        let colors = FZPalette.notPublished
        Text(FZStrings.string("feedzzie.myIdeas.notPublished"))
            .font(Self.font)
            .foregroundStyle(colors.ink)
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.vertical, 3)
            .background(
                colors.fill,
                in: RoundedRectangle(cornerRadius: Feedzzie.theme.cornerRadius, style: .continuous)
            )
            .accessibilityIdentifier("feedzzie.myIdeas.notPublished")
    }

    private static let font = Font.footnote.weight(.semibold)
    private static let horizontalPadding: CGFloat = 10

    /// The label in its font, with its margins, for measuring its widest
    /// word (``View/feedzzieWholeWords(_:)``).
    static var wordsRun: FZWordsRun {
        FZWordsRun(text: FZStrings.string("feedzzie.myIdeas.notPublished"), font: font, padding: horizontalPadding)
    }
}

// MARK: - Empty and failed

/// Nothing sent from this device yet: a tray in a dashed box, and that what
/// the person sends shows here, also while it waits for review.
@available(iOS 16, macOS 13, *)
struct FZMyIdeasEmptyState: View {
    var body: some View {
        let title = FZStrings.string("feedzzie.myIdeas.empty.title")
        let message = FZStrings.string("feedzzie.myIdeas.empty.message")
        VStack(spacing: 8) {
            Image(systemName: "tray")
                .font(.largeTitle.weight(.light))
                .foregroundStyle(FZPalette.secondaryInk)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .feedzzieWholeWords([FZWordsRun(text: title, font: .headline)])
            Text(message)
                .font(.subheadline)
                .foregroundStyle(FZPalette.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                .feedzzieWholeWords([FZWordsRun(text: message, font: .subheadline)])
        }
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(maxWidth: .infinity)
        .overlay {
            FZMyIdeasSurface.shape
                .strokeBorder(FZMyIdeasSurface.dash, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("feedzzie.myIdeas.empty")
    }
}

/// Under the intro when the server could not be asked: the rows stay as they
/// were, and "Try again" asks once more. Never an alert.
@available(iOS 16, macOS 13, *)
struct FZMyIdeasLoadNotice: View {
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(FZPalette.secondaryInk)
                .accessibilityHidden(true)
            Text(FZStrings.string("feedzzie.list.loadError.notice"))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: retry) {
                Text(FZStrings.string("feedzzie.action.retry"))
                    .fontWeight(.semibold)
                    .underline()
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("feedzzie.myIdeas.retry")
        }
        .font(.footnote)
        .foregroundStyle(Color.primary)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedzzie.myIdeas.loadNotice")
    }
}

// MARK: - Surfaces

/// The grouped surfaces of "My ideas", as the system draws a grouped list:
/// the page behind, the card of rows on it (in dark #000 and #1C1C1E on the
/// screen, a step lighter in a sheet), and the dashed edge of the empty box.
@available(iOS 16, macOS 13, *)
enum FZMyIdeasSurface {
    static var page: Color {
        #if canImport(UIKit)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    static var card: Color {
        #if canImport(UIKit)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    /// The empty box's dashed edge: #3A3A3C in dark, as the design draws it.
    static let dash = FZPalette.dynamic(light: FZRGB(rgb: 0xC7C7CC), dark: FZRGB(rgb: 0x3A3A3C))

    /// The card's and the empty box's corners: the theme's, a little rounder
    /// (14 pt by default, as the design).
    @MainActor
    static var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Feedzzie.theme.cornerRadius + 4, style: .continuous)
    }
}

@available(iOS 16, macOS 13, *)
#Preview("My ideas") {
    NavigationStack {
        FZMyIdeasView()
    }
}
