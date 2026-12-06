import AudiobookStudioCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showImporter = false
    @State private var showMaker = false
    @State private var showSettings = false
    @State private var resumeJob: URL?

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
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Label("API keys", systemImage: "key")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            showMaker = true
                            resumeJob = nil
                        } label: {
                            Label("Make audiobook", systemImage: "waveform")
                        }
                        Button {
                            showImporter = true
                        } label: {
                            Label("Import package", systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .disabled(library.isImporting)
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
            .sheet(isPresented: $showSettings) {
                NavigationStack { SettingsView() }
            }
            .sheet(isPresented: $showMaker, onDismiss: { library.reload() }) {
                BookMakerView(library: library.repository, resume: resumeJob) { _ in
                    library.reload()
                }
            }
            .safeAreaInset(edge: .top) {
                if let job = ProductionJobStore.incompleteJobs().first, !showMaker {
                    Button {
                        resumeJob = job
                        showMaker = true
                    } label: {
                        Text("Resume unfinished audiobook")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .background(.ultraThinMaterial)
                }
            }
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
            Text("Make an audiobook from an EPUB, PDF, or text file, or import a finished package. You can also drop a .zip into this app’s folder in the Files app.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                resumeJob = nil
                showMaker = true
            } label: {
                Text("Make audiobook")
                    .font(.headline)
                    .frame(minWidth: 180, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 8)
            Button {
                showImporter = true
            } label: {
                Text("Import package")
                    .font(.headline)
            }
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
