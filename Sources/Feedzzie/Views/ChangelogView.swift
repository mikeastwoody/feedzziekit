import SwiftUI

extension Feedzzie {

    /// A "What's New" changelog: the feed of shipped ideas that closes the loop on
    /// user feedback ("you asked, we built"). Each entry shows its title, the
    /// release note (when present), when it shipped, its vote count, and a
    /// "Shipped" tag.
    ///
    /// Drop it anywhere after ``Feedzzie/configure(apiKey:environment:)``
    /// (typically inside a `NavigationStack`):
    ///
    /// ```swift
    /// NavigationStack { Feedzzie.ChangelogView() }
    /// ```
    ///
    /// It fetches `GET /api/widget/changelog` once and lists the returned shipped
    /// ideas. Loading / empty / error states mirror ``Feedzzie/RoadmapView``.
    /// While ``FeedzzieConfig/closedLoop`` is ``FeedzzieConfig/Visibility/hide``
    /// (the default) it makes no request and shows the empty state.
    ///
    /// > Note: Targets the iOS 16 / macOS 13 floor.
    @available(iOS 16, macOS 13, *)
    struct ChangelogView: View {
        @StateObject private var viewModel: ChangelogVM
        @Environment(\.colorScheme) private var colorScheme

        /// Creates the changelog. `perPage` controls how many shipped ideas are
        /// fetched in the single request (server max 100).
        init(perPage: Int = 20) {
            _viewModel = StateObject(wrappedValue: ChangelogVM(perPage: perPage))
        }

        private var tint: Color {
            Feedzzie.theme.primaryColor.resolve(for: colorScheme)
        }

        private var title: String {
            FZStrings.string("feedzzie.changelog.title")
        }

        var body: some View {
            content
                .feedzzieFontDesign(Feedzzie.theme.fontDesign)
                .feedzzieNoHyphenation()
                .feedzzieNavigationTitle(title)
                .tint(tint)
                .task {
                    Feedzzie.emit(.changelogOpened)
                    await viewModel.load()
                }
                .refreshable { await viewModel.load() }
                .alert(
                    FZStrings.string("feedzzie.error.title"),
                    isPresented: errorBinding,
                    presenting: viewModel.errorMessage
                ) { _ in
                    Button(FZStrings.string("feedzzie.action.ok"), role: .cancel) {
                        viewModel.errorMessage = nil
                    }
                } message: { Text($0) }
        }

        // MARK: - Content states

        // Where the bar's large title would be cut, the title is a heading in
        // the content (the first row of the list, or above a loading / empty
        // state).
        // Loading and empty share one state screen, so a pull to refresh from
        // the empty state keeps the scroll view that runs it.
        @ViewBuilder
        private var content: some View {
            if viewModel.entries.isEmpty {
                FZBoardStateScreen(title: title, showsBranding: false) {
                    if viewModel.isLoading {
                        loadingState
                    } else {
                        emptyState
                    }
                }
            } else {
                changelogList
            }
        }

        private var loadingState: some View {
            ProgressView(FZStrings.string("feedzzie.changelog.loading"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("feedzzie.changelog.loading")
        }

        private var emptyState: some View {
            VStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(FZStrings.string("feedzzie.changelog.empty.title"))
                    .font(.headline)
                Text(FZStrings.string("feedzzie.changelog.empty.message"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("feedzzie.changelog.empty")
        }

        // MARK: - List

        private var changelogList: some View {
            List {
                FZTitleHeading(title: title)
                    .listRowSeparator(.hidden)
                Section {
                    ForEach(viewModel.entries) { entry in
                        ChangelogRow(idea: entry, tint: tint)
                    }
                } header: {
                    Text(FZStrings.string("feedzzie.changelog.header"))
                        .textCase(nil)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                }
            }
            .listStyle(.plain)
            .accessibilityIdentifier("feedzzie.changelog.list")
        }

        private var errorBinding: Binding<Bool> {
            Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        }
    }
}

// MARK: - Row

/// A single shipped-idea row: title + "Shipped" tag, the release note (if any),
/// then the shipped date and vote count. Read as one VoiceOver element.
@available(iOS 16, macOS 13, *)
private struct ChangelogRow: View {
    let idea: Idea
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: Feedzzie.theme.spacing(8)) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(idea.title)
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                shippedTag
            }
            if let note = idea.releaseNote, !note.isEmpty {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            footer
        }
        .padding(.vertical, Feedzzie.theme.spacing(6))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("feedzzie.changelog.row")
    }

    private var shippedTag: some View {
        Label {
            Text(FZStrings.string("feedzzie.changelog.shipped"))
        } icon: {
            Image(systemName: "shippingbox.fill")
        }
        .font(.caption2.weight(.semibold))
        .feedzzieLineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: Feedzzie.theme.cornerRadius, style: .continuous))
        .foregroundStyle(tint)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let shipped = idea.shippedAt {
                Label {
                    Text(shipped, style: .date)
                } icon: {
                    Image(systemName: "calendar")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .feedzzieLineLimit(1)
            }
            Label {
                Text(idea.voteCount, format: .number).monospacedDigit()
            } icon: {
                Image(systemName: Feedzzie.theme.voteIcon)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .accessibilityLabel(FZStrings.format("feedzzie.vote.count", idea.voteCount))
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }
}

@available(iOS 16, macOS 13, *)
#Preview("Changelog") {
    NavigationStack {
        Feedzzie.ChangelogView()
    }
}
