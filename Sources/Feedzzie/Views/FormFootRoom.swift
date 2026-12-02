import SwiftUI

/// The room a form leaves empty under its content while the content is
/// shorter than the screen: put above the form's last row, it takes that row
/// to the screen's foot (the new-idea sheet's branding footer). It is none
/// once the content fills the screen, so the row then simply ends the content.
/// It is measured from iOS 18 and macOS 15 (`onScrollGeometryChange`); before
/// them it is always none, and the row ends the content.
///
/// The keyboard never changes it: the form's visible height counts only while
/// it grows, until the form's width changes (a rotation, a resized window),
/// so the keyboard, which only lowers it, leaves the row at the foot, under
/// the keyboard, instead of lifting it above. Nothing is pinned: the row
/// scrolls with the form.
@available(iOS 16, macOS 13, *)
struct FZFormFootRoom: ViewModifier {
    @Binding var room: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content.modifier(Measured(room: $room))
        } else {
            content
        }
    }

    /// What the form's scroll geometry says about its room.
    fileprivate struct Heights: Equatable {
        let width: CGFloat
        let visible: CGFloat
        let content: CGFloat
    }

    @available(iOS 18, macOS 15, *)
    private struct Measured: ViewModifier {
        @Binding var room: CGFloat

        /// The content's height without the room.
        @State private var contentHeight: CGFloat = 0
        /// The tallest visible height at the current width: the one without
        /// the keyboard.
        @State private var restingHeight: CGFloat = 0
        @State private var width: CGFloat = 0

        func body(content: Content) -> some View {
            content
                .onScrollGeometryChange(for: Heights.self) { geometry in
                    Heights(
                        width: geometry.containerSize.width,
                        visible: geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom,
                        content: geometry.contentSize.height
                    )
                } action: { _, heights in
                    // The content was laid out with the current room.
                    contentHeight = heights.content - room
                    if heights.width != width {
                        width = heights.width
                        restingHeight = heights.visible
                    } else {
                        restingHeight = max(restingHeight, heights.visible)
                    }
                    let newRoom = max(0, (restingHeight - contentHeight).rounded(.down))
                    if abs(newRoom - room) >= 1 { room = newRoom }
                }
        }
    }
}
