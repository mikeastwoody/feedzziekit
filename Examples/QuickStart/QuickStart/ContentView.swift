import SwiftUI
import Feedzzie

/// Steps 5 and 6 of the integration guide: the app's own Settings screen,
/// which pushes the board with the number of unread notifications on its row,
/// and presents the same board in a sheet.
struct ContentView: View {
    @State private var unreadSuggestions = 0
    @State private var showsSuggestions = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        Feedzzie.FeedbackListView()
                    } label: {
                        Label("Suggestions", systemImage: "lightbulb")
                    }
                    .badge(unreadSuggestions)
                    .accessibilityIdentifier("quickstart.suggestions")

                    Button {
                        showsSuggestions = true
                    } label: {
                        Label("Suggestions in a sheet", systemImage: "rectangle.portrait.on.rectangle.portrait")
                    }
                    .accessibilityIdentifier("quickstart.suggestionsSheet")
                } footer: {
                    Text("Ideas, votes and the roadmap, from Feedzzie.")
                }
            }
            .navigationTitle("Settings")
            .task { unreadSuggestions = await Feedzzie.ideaUpdatesCount() }
            .sheet(isPresented: $showsSuggestions, onDismiss: {
                Task { unreadSuggestions = await Feedzzie.ideaUpdatesCount() }
            }) {
                Feedzzie.FeedbackScreen()
            }
        }
    }
}

#Preview {
    ContentView()
}
