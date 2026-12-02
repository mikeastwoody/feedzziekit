import SwiftUI

// Helpers to inspect and measure views without hosting them, shared by the
// sheet-chrome, board-title, comment-count, large-text and long-title tests.

/// The values of type `T` that `root` contains, in the order `Mirror` walks
/// them. An optional does not match by itself (the `as?` would unwrap it and
/// its content would appear twice): its content does.
func reflectedValues<T>(of type: T.Type, in root: Any) -> [T] {
    var found: [T] = []
    var visitedObjects = Set<ObjectIdentifier>()

    func visit(_ node: Any, depth: Int) {
        guard depth < 64 else { return }
        let mirror = Mirror(reflecting: node)
        if mirror.displayStyle == .class {
            guard visitedObjects.insert(ObjectIdentifier(node as AnyObject)).inserted else { return }
        }
        if mirror.displayStyle != .optional, let match = node as? T {
            found.append(match)
        }
        var level: Mirror? = mirror
        while let current = level {
            for child in current.children {
                visit(child.value, depth: depth + 1)
            }
            level = current.superclassMirror
        }
    }

    visit(root, depth: 0)
    return found
}

/// The width, in points, that `view` takes on one line at the Dynamic Type
/// `size`, measured by rendering it off screen at its ideal size.
@MainActor
func renderedWidth<V: View>(of view: V, size: DynamicTypeSize) -> Int? {
    let renderer = ImageRenderer(content: view.fixedSize().dynamicTypeSize(size))
    renderer.scale = 1
    return renderer.cgImage?.width
}

/// The height, in points, that `view` lays out to at `width` and the Dynamic
/// Type `size`, measured by rendering it off screen.
@MainActor
func renderedHeight<V: View>(of view: V, width: CGFloat, size: DynamicTypeSize) -> Int? {
    let renderer = ImageRenderer(content: view.frame(width: width).dynamicTypeSize(size))
    renderer.scale = 1
    return renderer.cgImage?.height
}

/// The strings of the `Text` values `root` contains, whatever font or colour
/// each one carries (a `Text` with a modifier is not equal to the bare one).
func reflectedStrings(in root: Any) -> [String] {
    reflectedValues(of: Text.self, in: root).compactMap {
        Mirror(reflecting: $0).descendant("storage", "verbatim") as? String
    }
}
