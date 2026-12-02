import SwiftUI

extension Feedzzie {

    /// A self-contained ``FeedbackListView`` wrapped in its **own**
    /// `NavigationStack`, so a host can present the whole feedback board modally
    /// without providing a stack of its own.
    ///
    /// The board is meant to be pushed onto the host's own navigation (for
    /// instance from its About screen), where the system's back button closes
    /// it: use ``FeedbackListView`` there. Present this screen only when the
    /// host has no stack to push onto:
    ///
    /// ```swift
    /// .sheet(isPresented: $showFeedback) {
    ///     Feedzzie.FeedbackScreen()
    /// }
    /// // or full-screen:
    /// .fullScreenCover(isPresented: $showFeedback) {
    ///     Feedzzie.FeedbackScreen()
    /// }
    /// ```
    ///
    /// When it is presented in a `.sheet` / `.fullScreenCover`, a "Done" button
    /// in the toolbar dismisses it (via `@Environment(\.dismiss)`), and a swipe
    /// down does not: the board closes only from "Done". The button is hidden
    /// when the screen is embedded rather than presented. The title is
    /// ``FeedzzieConfig/boardTitle``.
    ///
    /// > Important: Use this standalone entry point when you do **not** already
    /// > have a `NavigationStack`. If you do (e.g. inside a tab or a pushed
    /// > destination), use ``FeedbackListView`` directly instead — nesting two
    /// > `NavigationStack`s breaks back-gesture routing.
    @available(iOS 16, macOS 13, *)
    public struct FeedbackScreen: View {
        private let perPage: Int
        private let startWithNewIdea: Bool
        @Environment(\.isPresented) private var isPresented
        @Environment(\.dismiss) private var dismiss

        /// - Parameters:
        ///   - perPage: page size for the ideas list (default 20).
        ///   - startWithNewIdea: present the submit-idea sheet on first appearance
        ///     (deep-link entry point), unless the board's `/config` has already
        ///     turned `allow_anonymous_submissions` off. Default `false`.
        public init(perPage: Int = 20, startWithNewIdea: Bool = false) {
            self.perPage = perPage
            self.startWithNewIdea = startWithNewIdea
        }

        public var body: some View {
            NavigationStack {
                FeedbackListView(perPage: perPage, startWithNewIdea: startWithNewIdea)
                    .toolbar { DoneToolbarItem(isPresented: isPresented, dismiss: dismiss) }
            }
            .interactiveDismissDisabled()
        }
    }

    /// A self-contained ``RoadmapView`` wrapped in its **own** `NavigationStack`,
    /// so a host can present the roadmap board modally without a stack of its own:
    ///
    /// ```swift
    /// .sheet(isPresented: $showRoadmap) {
    ///     Feedzzie.RoadmapScreen()
    /// }
    /// ```
    ///
    /// A "Done" button appears when it is presented modally. Use this
    /// standalone; use ``RoadmapView`` directly when you already have a
    /// `NavigationStack` (don't double-wrap).
    @available(iOS 16, macOS 13, *)
    public struct RoadmapScreen: View {
        private let perPage: Int
        @Environment(\.isPresented) private var isPresented
        @Environment(\.dismiss) private var dismiss

        /// - Parameter perPage: how many ideas to fetch for the board (server max 100).
        public init(perPage: Int = 100) {
            self.perPage = perPage
        }

        public var body: some View {
            NavigationStack {
                RoadmapView(perPage: perPage)
                    .toolbar { DoneToolbarItem(isPresented: isPresented, dismiss: dismiss) }
            }
        }
    }

    /// A self-contained ``ChangelogView`` wrapped in its **own** `NavigationStack`,
    /// so a host can present the "What's New" feed modally without a stack of its
    /// own:
    ///
    /// ```swift
    /// .sheet(isPresented: $showChangelog) {
    ///     Feedzzie.ChangelogScreen()
    /// }
    /// ```
    ///
    /// A "Done" button appears when it is presented modally. Use this
    /// standalone; use ``ChangelogView`` directly when you already have a
    /// `NavigationStack` (don't double-wrap).
    @available(iOS 16, macOS 13, *)
    struct ChangelogScreen: View {
        private let perPage: Int
        @Environment(\.isPresented) private var isPresented
        @Environment(\.dismiss) private var dismiss

        /// - Parameter perPage: how many shipped ideas to fetch (server max 100).
        init(perPage: Int = 20) {
            self.perPage = perPage
        }

        var body: some View {
            NavigationStack {
                ChangelogView(perPage: perPage)
                    .toolbar { DoneToolbarItem(isPresented: isPresented, dismiss: dismiss) }
            }
        }
    }
}

// MARK: - Shared "Done" toolbar item

/// Renders the dismiss button in the leading toolbar slot, but only while the
/// enclosing screen is actually presented (a sheet / cover): "Done", in words
/// on every iOS version. Leading keeps it clear of the board's trailing sort
/// menu.
@available(iOS 16, macOS 13, *)
private struct DoneToolbarItem: ToolbarContent {
    let isPresented: Bool
    let dismiss: DismissAction

    var body: some ToolbarContent {
        if isPresented {
            ToolbarItem(placement: .cancellationAction) {
                FZToolbarRoleButton(.close, title: FZStrings.string("feedzzie.action.done")) { dismiss() }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("feedzzie.screen.done")
            }
        }
    }
}

@available(iOS 16, macOS 13, *)
#Preview("FeedbackScreen (modal)") {
    Text("Host")
        .sheet(isPresented: .constant(true)) {
            Feedzzie.FeedbackScreen()
        }
}

@available(iOS 16, macOS 13, *)
#Preview("RoadmapScreen (modal)") {
    Text("Host")
        .sheet(isPresented: .constant(true)) {
            Feedzzie.RoadmapScreen()
        }
}

@available(iOS 16, macOS 13, *)
#Preview("ChangelogScreen (modal)") {
    Text("Host")
        .sheet(isPresented: .constant(true)) {
            Feedzzie.ChangelogScreen()
        }
}
