import AudiobookStudioCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Group {
                if library.books.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(library.books) { book in
                            NavigationLink {
                                ReaderView(bookID: book.id)
                            } label: {
                                BookRow(book: book, progress: library.progress(for: book))
                            }
                            .swipeActions {
                                Button(role: .destructive) {
                                    library.delete(book)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    library.delete(book)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Audiobook Studio")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Label("Import", systemImage: "plus")
                    }
                    .disabled(library.isImporting)
                    .accessibilityLabel("Import book")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if library.isImporting {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Importing…")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(.ultraThinMaterial)
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.zip, .folder],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        library.importURL(url)
                    }
                case .failure(let error):
                    library.importError = error.localizedDescription
                }
            }
            .alert(
                "Couldn't import",
                isPresented: Binding(
                    get: { library.importError != nil },
                    set: { if !$0 { library.importError = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(library.importError ?? "")
            }
            .onOpenURL { library.importURL($0) }
            .onAppear {
                library.reload()
                library.ingestDocuments()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    library.reload()
                    library.ingestDocuments()
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "books.vertical")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("No audiobooks yet")
                .font(.title2.weight(.semibold))
            Text("Import a book package, or drop a .zip into this app’s folder in the Files app. Everything stays on this phone.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                showImporter = true
            } label: {
                Text("Import package")
                    .font(.headline)
                    .frame(minWidth: 180, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 8)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BookRow: View {
    let book: LibraryBook
    let progress: ListeningProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(book.title)
                .font(.system(.headline, design: .serif))
            Text(book.author)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ProgressView(value: progress.fraction)
                .accessibilityLabel("Progress")
                .accessibilityValue("\(percent) percent")
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }

    private var percent: Int {
        Int((progress.fraction * 100).rounded())
    }

    private var detail: String {
        let listened = progress.fraction > 0.001 || progress.timeSeconds > 0.5
        guard listened, let title = progress.chapterTitle else {
            return "Not started"
        }
        return "\(title) · \(percent)%"
    }
}
