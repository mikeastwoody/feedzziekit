#if canImport(UIKit) && os(iOS)
import SwiftUI
import UIKit

@available(iOS 16, *)
public extension Feedzzie {

    /// Wraps the whole Feedzzie feedback board in a `UIViewController`, ready to
    /// present from a UIKit app.
    ///
    /// The returned controller hosts ``Feedzzie/FeedbackScreen`` — the standalone
    /// entry point that carries its **own** `NavigationStack`, and a "Done"
    /// button when presented modally, with no swipe down to close — so a UIKit
    /// host doesn't need to supply any SwiftUI navigation of its own. Pushed onto
    /// a `UINavigationController` it would show a second bar under the host's;
    /// a SwiftUI host pushes ``Feedzzie/FeedbackListView`` instead. Call
    /// ``Feedzzie/configure(apiKey:environment:)`` once before this.
    ///
    /// ```swift
    /// // From a UIViewController:
    /// present(Feedzzie.makeFeedbackViewController(), animated: true)
    /// ```
    ///
    /// - Returns: a `UIHostingController` wrapping ``Feedzzie/FeedbackScreen``.
    /// - Note: iOS 16+.
    static func makeFeedbackViewController() -> UIViewController {
        UIHostingController(rootView: Feedzzie.FeedbackScreen())
    }

    /// Wraps the Feedzzie roadmap board in a `UIViewController`, ready to
    /// present from a UIKit app.
    ///
    /// The returned controller hosts ``Feedzzie/RoadmapScreen`` (its own
    /// `NavigationStack` + "Done" when presented), so a UIKit host needs no
    /// SwiftUI navigation of its own. Call
    /// ``Feedzzie/configure(apiKey:environment:)`` once before this.
    ///
    /// ```swift
    /// present(Feedzzie.makeRoadmapViewController(), animated: true)
    /// ```
    ///
    /// - Returns: a `UIHostingController` wrapping ``Feedzzie/RoadmapScreen``.
    /// - Note: iOS 16+.
    static func makeRoadmapViewController() -> UIViewController {
        UIHostingController(rootView: Feedzzie.RoadmapScreen())
    }

    /// Wraps the Feedzzie "What's New" changelog in a `UIViewController`, ready to
    /// present from a UIKit app.
    ///
    /// The returned controller hosts ``Feedzzie/ChangelogScreen`` (its own
    /// `NavigationStack` + "Done" when presented), so a UIKit host needs no
    /// SwiftUI navigation of its own. Call
    /// ``Feedzzie/configure(apiKey:environment:)`` once before this.
    ///
    /// ```swift
    /// present(Feedzzie.makeChangelogViewController(), animated: true)
    /// ```
    ///
    /// - Returns: a `UIHostingController` wrapping ``Feedzzie/ChangelogScreen``.
    /// - Note: iOS 16+.
    internal static func makeChangelogViewController() -> UIViewController {
        UIHostingController(rootView: Feedzzie.ChangelogScreen())
    }
}
#endif
