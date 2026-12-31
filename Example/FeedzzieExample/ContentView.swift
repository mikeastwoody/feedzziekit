import SwiftUI
import Feedzzie

/// Chooses which Feedzzie screen to show at launch, driven by the
/// `FZ_DEMO_SCREEN` environment variable so screenshots can be scripted:
///
/// - `list`    → the feedback board, pushed from the host's About screen (default)
/// - `about`   → the host's About screen with its "Suggestions" row, the board
///   not yet pushed: a tap on the row opens it, as in the SDK's demo video
/// - `roadmap` → the status-grouped roadmap
/// - `submit`  → the board with the "new idea" sheet auto-presented
/// - `detail`  → a single idea's detail screen (with comments)
/// - `sheet`   → the standalone board presented in a sheet, with its "Done" button
/// - `sheet-pushed` → the board pushed from Settings › About in a sheet, as
///   the Hazlo app opens it
/// - `deep-link` → the board, over a screen with a "New idea" link that pushes
///   another board with `startWithNewIdea: true`: a deep link that arrives with
///   the app already running, once `/config` has answered
///
/// `FZ_DEMO_WIDTH` (points) narrows the screen to a centred column that wide,
/// to show on a wider simulator how a narrower iPhone (320 pt) lays it out.
/// `FZ_DEMO_APPEARANCE` (`light` or `dark`) forces the appearance, sheets
/// included, so a scripted run captures both.
struct ContentView: View {
    private var screen: String {
        ProcessInfo.processInfo.environment["FZ_DEMO_SCREEN"] ?? "list"
    }

    private var appearance: ColorScheme? {
        switch ProcessInfo.processInfo.environment["FZ_DEMO_APPEARANCE"] {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    var body: some View {
        demoScreen
            .demoWidth()
            .preferredColorScheme(appearance)
    }

    @ViewBuilder
    private var demoScreen: some View {
        switch screen {
        case "roadmap":
            NavigationStack { Feedzzie.RoadmapView() }
        case "submit":
            AboutHost(startWithNewIdea: true)
        case "about":
            AboutHost(startWithNewIdea: false, opensTheBoard: false)
        case "detail":
            NavigationStack { Feedzzie.IdeaDetailView(idea: DemoData.sampleIdea) }
        case "sheet":
            SheetHost()
        case "sheet-pushed":
            PushedInASheetHost()
        case "deep-link":
            LaterDeepLinkHost()
        default:
            AboutHost(startWithNewIdea: false)
        }
    }
}

/// The host's About screen with the board pushed on top, as an app opens it
/// from its settings: the system's back button ("‹ About") closes it. The
/// path is a `NavigationPath`, not a typed array, because the board's rows push
/// `Idea` values onto the same stack. With `opensTheBoard` false it starts on
/// About, and the "Suggestions" row pushes the board.
private struct AboutHost: View {
    let startWithNewIdea: Bool
    @State private var path: NavigationPath

    init(startWithNewIdea: Bool, opensTheBoard: Bool = true) {
        self.startWithNewIdea = startWithNewIdea
        _path = State(initialValue: opensTheBoard ? NavigationPath([DemoRoute.board]) : NavigationPath())
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                NavigationLink(value: DemoRoute.board) {
                    Label(String(localized: "Suggestions"), systemImage: "lightbulb")
                }
                .accessibilityIdentifier("demo.about.suggestions")
            }
            .navigationTitle(String(localized: "About"))
            .navigationDestination(for: DemoRoute.self) { _ in
                Feedzzie.FeedbackListView(startWithNewIdea: startWithNewIdea)
            }
        }
    }
}

private enum DemoRoute: Hashable {
    case about
    case board
}

/// Presents `Feedzzie.FeedbackScreen` in a sheet at launch, for a host with
/// no navigation stack to push the board onto.
private struct SheetHost: View {
    @State private var isPresented = true

    var body: some View {
        Button("Open the board") { isPresented = true }
            .sheet(isPresented: $isPresented) {
                Feedzzie.FeedbackScreen()
                    .demoWidth()
            }
    }
}

/// The board in a sheet at launch, pushed as the Hazlo app pushes it inside
/// its Settings sheet: Settings (the stack's root, with a large title) ›
/// About (with an inline title) › the board.
private struct PushedInASheetHost: View {
    @State private var isPresented = true
    @State private var path = NavigationPath([DemoRoute.about, DemoRoute.board])

    var body: some View {
        Button("Open the board") { isPresented = true }
            .sheet(isPresented: $isPresented) {
                NavigationStack(path: $path) {
                    List {
                        NavigationLink(value: DemoRoute.about) {
                            Text(String(localized: "About"))
                        }
                    }
                    .navigationTitle(Text(verbatim: "Settings"))
                    .navigationDestination(for: DemoRoute.self) { route in
                        switch route {
                        case .about:
                            List {
                                NavigationLink(value: DemoRoute.board) {
                                    Label(String(localized: "Suggestions"), systemImage: "lightbulb")
                                }
                            }
                            .navigationTitle(String(localized: "About"))
                            .navigationBarTitleDisplayMode(.inline)
                        case .board:
                            Feedzzie.FeedbackListView()
                        }
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .demoWidth()
            }
    }
}

/// The board at launch, over a screen whose "New idea" link pushes another
/// board with `startWithNewIdea: true`, as a deep link that arrives with the
/// app already running would: back from the first board, `/config` has answered.
private struct LaterDeepLinkHost: View {
    private enum Route: Hashable {
        case board
        case newIdea
    }

    @State private var path = NavigationPath([Route.board])

    var body: some View {
        NavigationStack(path: $path) {
            List {
                NavigationLink(value: Route.newIdea) {
                    Text(verbatim: "New idea")
                }
            }
            .navigationTitle(String(localized: "About"))
            .navigationDestination(for: Route.self) { route in
                Feedzzie.FeedbackListView(startWithNewIdea: route == .newIdea)
            }
        }
    }
}

extension View {
    /// The view in a centred column `FZ_DEMO_WIDTH` points wide, over a grey
    /// margin, when that variable is set; the view as is otherwise.
    func demoWidth() -> some View {
        modifier(DemoWidth())
    }
}

private struct DemoWidth: ViewModifier {
    private var width: CGFloat? {
        ProcessInfo.processInfo.environment["FZ_DEMO_WIDTH"].flatMap { Double($0) }.map { CGFloat($0) }
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if let width {
            content
                .frame(width: width)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .systemGray3).ignoresSafeArea())
        } else {
            content
        }
    }
}

/// Canned data used by the `detail` demo screen. The idea is decoded from JSON
/// (rather than built with the memberwise initializer) to exercise the exact
/// `.convertFromSnakeCase` + ISO8601 decode path the SDK uses on the wire. Its
/// id matches what `DemoMockURLProtocol` serves comments for, so the detail
/// screen shows the three sample comments.
enum DemoData {
    static let sampleIdea: Idea = {
        let json = """
        {
          "id": "idea-dark-mode",
          "title": "Dark mode",
          "description": "A true black theme for OLED screens so late-night browsing is easier on the eyes.",
          "status": "open",
          "vote_count": 48,
          "comment_count": 5,
          "created_at": "2026-05-12T10:00:00.000Z",
          "topic": { "name": "UI", "color": "#6366f1" },
          "author_ref": "author-ana"
        }
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            let withFractional = ISO8601DateFormatter()
            withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = withFractional.date(from: string) { return date }
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            if let date = plain.date(from: string) { return date }
            throw DecodingError.dataCorruptedError(
                in: try decoder.singleValueContainer(),
                debugDescription: "Invalid ISO8601 date: \(string)"
            )
        }
        // Falls back to a memberwise-built idea if the literal ever breaks; the
        // literal is valid, so this force-unwrap is safe in the demo.
        return try! decoder.decode(Idea.self, from: Data(json.utf8))
    }()
}

#Preview {
    ContentView()
}
