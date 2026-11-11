import AudiobookStudioCore
import SwiftUI
import UniformTypeIdentifiers

struct BookMakerView: View {
    @StateObject private var model: BookMakerModel
    @Environment(\.dismiss) private var dismiss
    @State private var showFile = false
    var onFinished: (UUID) -> Void

    init(library: LibraryRepository, resume job: URL? = nil, onFinished: @escaping (UUID) -> Void) {
        _model = StateObject(wrappedValue: BookMakerModel(library: library))
        self.onFinished = onFinished
        self.resumeJob = job
    }

    private let resumeJob: URL?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Make audiobook")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
        }
        .onAppear {
            if let resumeJob {
                model.resume(resumeJob)
            }
        }
        .fileImporter(isPresented: $showFile, allowedContentTypes: Self.bookTypes, allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                model.importFile(url)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.step {
        case .choose:
            VStack(spacing: 16) {
                Text("Choose an EPUB, PDF, or text file. Nothing is sent until you confirm the cost.")
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Button("Choose book") { showFile = true }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
            .padding()
        case .chapters:
            chapterList
        case .confirm:
            confirmation
        case .working:
            VStack(spacing: 16) {
                ProgressView(value: model.progressFraction)
                Text(model.progressText)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Button("Cancel", role: .cancel) { model.cancel() }
            }
            .padding()
        case .cast:
            castList
        case .done(let id):
            VStack(spacing: 16) {
                Image(systemName: "checkmark.circle")
                    .font(.largeTitle)
                Text("The audiobook is in your library.")
                Button("Open library") {
                    onFinished(id)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        case .failed(let message):
            ContentUnavailableView("Couldn't make the audiobook", systemImage: "exclamationmark.triangle", description: Text(message))
        }
    }

    private var chapterList: some View {
        List {
            if let book = model.book {
                Section(book.title) {
                    ForEach(book.chapters) { chapter in
                        Toggle(isOn: Binding(
                            get: { model.selected.contains(chapter.index) },
                            set: { isOn in
                                if isOn { model.selected.insert(chapter.index) } else { model.selected.remove(chapter.index) }
                            }
                        )) {
                            VStack(alignment: .leading) {
                                Text(chapter.title)
                                Text("\(chapter.paragraphs.count) paragraphs")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button("Review cost") { model.reviewCost() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding()
                .disabled(model.selected.isEmpty)
        }
    }

    private var confirmation: some View {
        List {
            if let estimate = model.estimate {
                Section("Estimate") {
                    ForEach(Array(estimate.lines.enumerated()), id: \.offset) { _, line in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(line.label).font(.headline)
                            Text(line.detail).font(.caption).foregroundStyle(.secondary)
                            Text(formatUSD(line.usd)).font(.body.monospacedDigit())
                        }
                    }
                    LabeledContent("Total", value: formatUSD(estimate.usd))
                }
                Section("Notes") {
                    ForEach(estimate.notes, id: \.self) { note in
                        Text(note).font(.footnote)
                    }
                    Text("Prices were checked \(AudiobookPricing.checkedOn). Source: \(AudiobookPricing.openAIPricingPage) and \(AudiobookPricing.elevenLabsPricingPage).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button("Make audiobook") { model.makeAudiobook() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding()
        }
    }

    private var castList: some View {
        List(model.cast, id: \.name) { member in
            VStack(alignment: .leading, spacing: 6) {
                Text(member.name).font(.headline)
                Text("\(member.gender), \(member.age), \(member.tone)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Voice", selection: Binding(
                    get: { model.voiceChoice[member.name] ?? "" },
                    set: { model.updateVoice(for: member.name, voiceID: $0) }
                )) {
                    ForEach(model.voiceOptions, id: \.id) { voice in
                        Text(voice.name).tag(voice.id)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button("Render audio") { model.renderAudio() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding()
        }
    }

    private static var bookTypes: [UTType] {
        [UTType(filenameExtension: "epub") ?? .data, .pdf, .plainText]
    }
}

private func formatUSD(_ value: Decimal) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.currencyCode = "USD"
    return formatter.string(from: value as NSDecimalNumber) ?? "\(value)"
}
