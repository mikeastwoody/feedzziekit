import SwiftUI

/// One of the board's status tabs: "All" (`status == nil`) or one status, with
/// its number of ideas when the server sent ``IdeaCounts``.
struct FZStatusTab: Identifiable, Hashable, Sendable {
    let status: IdeaStatus?
    /// `nil` when the server sent no number for it: the tab shows its name
    /// alone.
    let count: Int?

    var id: String { status?.rawValue ?? "all" }

    /// The tabs for `counts`: "All", then every status of ``IdeaStatus/flow``
    /// in that order, whether or not it has ideas. Ideas in other statuses
    /// show only under "All". Without counts the tabs are the same, with no
    /// numbers.
    static func tabs(for counts: IdeaCounts?) -> [FZStatusTab] {
        [FZStatusTab(status: nil, count: counts?.all)]
            + IdeaStatus.flow.map { FZStatusTab(status: $0, count: counts?.count(for: $0)) }
    }

    /// The tab's name: a plural of the status ("Open", "Abiertas").
    @MainActor
    var name: String {
        guard let status else { return FZStrings.string("feedzzie.filter.all") }
        switch status {
        case .open: return FZStrings.string("feedzzie.tab.open")
        case .planned: return FZStrings.string("feedzzie.tab.planned")
        case .inProgress: return FZStrings.string("feedzzie.tab.inProgress")
        case .shipped: return FZStrings.string("feedzzie.tab.shipped")
        default: return StatusBadge.label(for: status)
        }
    }

    /// What the tab reads: its name, and its number when it has one
    /// ("Open (5)").
    @MainActor
    var title: String {
        guard let count else { return name }
        return FZStrings.format("feedzzie.tab.count", name, count)
    }
}

/// The board's status tabs, fixed under its title in the board's band and
/// scrolling sideways:
/// each on the band's glass (``View/feedzziePillGlass(isSelected:tint:isModernOS:)``),
/// the chosen one tinted with the accent and its name in semibold, every name
/// in the primary ink. A tab never cuts its name; at large text sizes the row
/// scrolls further, and it stops growing at ``largestTextSize``, where a touch
/// and hold shows a tab's name in the Large Content Viewer.
@available(iOS 16, macOS 13, *)
struct FZStatusTabBar: View {
    let tabs: [FZStatusTab]
    let selected: IdeaStatus?
    let tint: Color
    let select: (IdeaStatus?) -> Void

    /// The largest text size the tabs follow: past it, a fixed band of tabs
    /// would take a third of the screen above the ideas.
    static let largestTextSize = DynamicTypeSize.accessibility2

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tabs) { tab in
                    FZStatusTabChip(tab: tab, isSelected: tab.status == selected, tint: tint) {
                        select(tab.status)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            #if canImport(UIKit) && os(iOS)
            .background(FZRowIgnoresVerticalDrags())
            #endif
        }
        .dynamicTypeSize(...Self.largestTextSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedzzie.list.tabs")
    }
}

#if canImport(UIKit) && os(iOS)
/// Keeps the row of tabs where it is under a drag that starts more vertical
/// than sideways, such as a pull down whose thumb drifts sideways. On iOS 26.5
/// the row's own pan waits only for 10 pt of sideways movement, then scrolls
/// the row by the drift and leaves it there, with or without
/// `isDirectionalLockEnabled`. In the row's content, this finds the row's
/// scroll view above it and makes the row's pan wait on a pan that begins only
/// on such a drag. That pan recognizes alongside every other gesture, so a
/// sheet still follows the drag; a sideways swipe still scrolls the row, and a
/// tap still reaches its tab.
private struct FZRowIgnoresVerticalDrags: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {}

    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let row = ancestor as? UIScrollView,
                  !(row.gestureRecognizers ?? []).contains(where: { $0 is VerticalDrag })
            else { return }
            let drag = VerticalDrag(target: nil, action: nil)
            row.addGestureRecognizer(drag)
            row.panGestureRecognizer.require(toFail: drag)
        }
    }

    /// A pan that begins only when it has moved more down or up than
    /// sideways, and never stops another gesture.
    final class VerticalDrag: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
        override init(target: Any?, action: Selector?) {
            super.init(target: target, action: action)
            delegate = self
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            let move = translation(in: view)
            return abs(move.y) > abs(move.x)
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
#endif

/// One status tab: 36 pt tall at the default text size inside a 44 pt tap
/// target, on the band's glass, selected with the `.isSelected` trait.
@available(iOS 16, macOS 13, *)
struct FZStatusTabChip: View {
    let tab: FZStatusTab
    let isSelected: Bool
    let tint: Color
    /// See ``FZAdaptive``: tests pin it to walk the pre-iOS 26 branch.
    var isModernOS: Bool = FZAdaptive.isModernOS
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(tab.title)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .feedzziePillGlass(isSelected: isSelected, tint: tint, isModernOS: isModernOS)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer {
            Text(tab.title)
        }
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("feedzzie.list.tab.\(tab.id)")
    }
}

@available(iOS 16, macOS 13, *)
#Preview("Status tabs") {
    FZStatusTabBar(
        tabs: FZStatusTab.tabs(for: IdeaCounts(all: 12, byStatus: [
            .open: 5, .underConsideration: 0, .planned: 3, .inProgress: 2, .shipped: 2, .closed: 0,
        ])),
        selected: nil,
        tint: .indigo
    ) { _ in }
}
