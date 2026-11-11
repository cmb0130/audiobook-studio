import AudiobookStudioCore
import Foundation
import SwiftUI

@MainActor
final class LibraryModel: ObservableObject {
    let repository: LibraryRepository
    @Published private(set) var books: [LibraryBook] = []
    @Published private(set) var isImporting = false
    @Published var importError: String?
    private var inFlight: Set<String> = []

    init(repository: LibraryRepository? = nil) {
        if let repository {
            self.repository = repository
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("AudiobookStudio", isDirectory: true)
            self.repository = LibraryRepository(rootDirectory: base)
        }
        reload()
    }

    func reload() {
        books = repository.books()
    }

    func progress(for book: LibraryBook) -> ListeningProgress {
        repository.progress(for: book)
    }

    func delete(_ book: LibraryBook) {
        do {
            try repository.deleteBook(id: book.id)
        } catch {
            importError = error.localizedDescription
        }
        reload()
    }

    func ingestDocuments() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var pending: [URL] = []
        func walk(_ directory: URL, depth: Int) {
            guard let items = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            ) else { return }
            for url in items {
                let name = url.lastPathComponent
                if name.hasPrefix(".") || name == "__MACOSX" { continue }
                var isDirectory: ObjCBool = false
                _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                if !isDirectory.boolValue && url.pathExtension.lowercased() == "zip" {
                    pending.append(url)
                } else if isDirectory.boolValue,
                          FileManager.default.fileExists(atPath: url.appendingPathComponent("package.json").path) {
                    pending.append(url)
                } else if isDirectory.boolValue, depth < 2 {
                    walk(url, depth: depth + 1)
                }
            }
        }
        walk(documents, depth: 0)
        for url in pending {
            importURL(url)
        }
    }

    func importURL(_ url: URL) {
        let key = url.standardizedFileURL.path
        guard inFlight.insert(key).inserted else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        let removeSource = Self.isInsideDocuments(url)
        isImporting = true
        let repository = repository
        Task {
            let message: String? = await Task.detached {
                do {
                    _ = try repository.importPackage(at: url)
                    if removeSource {
                        try? FileManager.default.removeItem(at: url)
                    }
                    return nil as String?
                } catch {
                    return error.localizedDescription
                }
            }.value
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
            self.finishImport(key: key, error: message)
        }
    }

    private func finishImport(key: String, error: String?) {
        inFlight.remove(key)
        isImporting = !inFlight.isEmpty
        if let error {
            importError = error
        }
        reload()
    }

    private static func isInsideDocuments(_ url: URL) -> Bool {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].standardizedFileURL
        let path = url.standardizedFileURL.path
        let root = documents.path
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(prefix)
    }
}
