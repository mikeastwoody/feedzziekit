import UIKit

/// Notes in a file, 30 times a second, where the board's row of tabs draws its
/// tabs, whether a reload is running, how many requests the demo's server has
/// received and how many pulls reached a refresh control, one line per moment:
/// `<x> <y> <1 while a reload runs, else 0> <requests> <pulls>`, in the
/// window's points.
///
/// A UI test cannot look at the board during a reload: a gesture returns once
/// the app is idle, and the app is not idle until after the reload has ended.
/// It reads this file instead. A pull the SDK ignores can open and close its
/// refresh control between two moments; the count of pulls still shows it
/// reached the control.
@MainActor
enum DemoTabsWatch {
    private static var file: FileHandle?
    private static var timer: Timer?
    /// How many times a refresh control asked for a reload (`.valueChanged`).
    private static var pulls = 0
    /// The refresh controls already counted.
    private static var counted: Set<ObjectIdentifier> = []
    private static var counter: PullCounter?

    /// Counts each pull that reaches a refresh control.
    @MainActor
    private final class PullCounter: NSObject {
        @objc func pulled() {
            DemoTabsWatch.pulls += 1
        }
    }

    static func start(writingTo path: String) {
        FileManager.default.createFile(atPath: path, contents: nil)
        file = FileHandle(forWritingAtPath: path)
        counter = PullCounter()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
            MainActor.assumeIsolated { noteTheMoment() }
        }
        // `.common`, to keep noting while a finger is down.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private static func noteTheMoment() {
        var row: UIScrollView?
        var isReloading = false
        for scene in UIApplication.shared.connectedScenes {
            for window in (scene as? UIWindowScene)?.windows ?? [] {
                inspect(window, row: &row, isReloading: &isReloading)
            }
        }
        guard let row, let window = row.window else { return }
        // (0, 0) in a scroll view is the start of its content: this moves
        // with the tabs, by however the row scrolls them.
        let origin = row.convert(CGPoint.zero, to: window)
        let requests = DemoMockURLProtocol.requestsSoFar
        file?.write(Data("\(origin.x) \(origin.y) \(isReloading ? 1 : 0) \(requests) \(pulls)\n".utf8))
    }

    private static func inspect(_ view: UIView, row: inout UIScrollView?, isReloading: inout Bool) {
        if let scroll = view as? UIScrollView {
            let control = scroll.refreshControl ?? scroll.subviews.lazy.compactMap { $0 as? UIRefreshControl }.first
            if let control, let counter, counted.insert(ObjectIdentifier(control)).inserted {
                control.addTarget(counter, action: #selector(PullCounter.pulled), for: .valueChanged)
            }
            if control?.isRefreshing == true { isReloading = true }
            if isRowOfTabs(scroll) { row = scroll }
        }
        for child in view.subviews {
            inspect(child, row: &row, isReloading: &isReloading)
        }
    }

    /// The board has one scroll view that is wide, short and scrolls sideways.
    private static func isRowOfTabs(_ scroll: UIScrollView) -> Bool {
        !(scroll is UICollectionView)
            && scroll.bounds.height < scroll.bounds.width / 2
            && scroll.contentSize.width > scroll.bounds.width
            && scroll.contentSize.height <= scroll.bounds.height + 1
    }
}
