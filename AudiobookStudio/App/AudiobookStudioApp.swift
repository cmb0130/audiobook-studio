import SwiftUI

@main
struct AudiobookStudioApp: App {
    @StateObject private var library = LibraryModel()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .tint(.accentColor)
        }
    }
}
