import AudiobookStudioCore
import Foundation

enum MakerPreferences {
    static var chatModel: String {
        UserDefaults.standard.string(forKey: "openaiChatModel") ?? AudiobookPricing.defaultChatModel
    }
    static var speechModel: String {
        UserDefaults.standard.string(forKey: "openaiSpeechModel") ?? AudiobookPricing.defaultSpeechModel
    }
    static var elevenLabsModel: String {
        UserDefaults.standard.string(forKey: "elevenLabsModel") ?? AudiobookPricing.defaultElevenLabsModel
    }
    static var provider: VoiceProviderKind {
        VoiceProviderKind(rawValue: UserDefaults.standard.string(forKey: "voiceProvider") ?? "") ?? .openAI
    }
}

@MainActor
final class BookMakerModel: ObservableObject {
    enum Step {
        case choose
        case chapters
        case confirm
        case working
        case cast
        case done(UUID)
        case failed(String)
    }

    @Published var step: Step = .choose
    @Published var book: SourceBook?
    @Published var selected: Set<Int> = []
    @Published var estimate: CostEstimate?
    @Published var progressText = ""
    @Published var progressFraction = 0.0
    @Published var cast: [CastMember] = []
    @Published var voiceOptions: [CatalogVoice] = []
    @Published var voiceChoice: [String: String] = [:]

    private let secrets: SecretStore
    private let http: HTTPClient
    private let library: LibraryRepository
    private var jobURL: URL?
    private var checkpoint = ProductionCheckpoint(bookTitle: "")
    private var segments: [SpokenSegmentDraft] = []
    private var work: Task<Void, Never>?
    private var cancelled = false

    init(
        secrets: SecretStore = KeychainSecretStore(),
        http: HTTPClient = URLSessionHTTPClient(),
        library: LibraryRepository
    ) {
        self.secrets = secrets
        self.http = http
        self.library = library
    }

    func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        Task {
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let parsed = try Self.parse(url)
                book = parsed
                selected = Set(parsed.chapters.map(\.index))
                step = .chapters
            } catch {
                step = .failed(error.localizedDescription)
            }
        }
    }

    func resume(_ job: URL) {
        do {
            let parsed = try ProductionJobStore.loadBook(from: job)
            book = parsed
            jobURL = job
            checkpoint = ProductionCheckpoint.load(from: ProductionJobStore.checkpointURL(in: job))
                ?? ProductionCheckpoint(bookTitle: parsed.title)
            selected = Set(parsed.chapters.map(\.index))
            segments = QuoteSegmenter.segment(chapters: parsed.chapters)
            cast = checkpoint.cast
            voiceChoice = checkpoint.voiceOverrides
            if checkpoint.phase == "cast" || checkpoint.phase == "speech" {
                voiceOptions = OpenAIVoiceCatalog.tts1
                prepareVoicesForReview()
                step = .cast
            } else if checkpoint.phase == "attributing" {
                step = .working
                beginPaidWork(resume: true)
            } else {
                step = .chapters
            }
        } catch {
            step = .failed(error.localizedDescription)
        }
    }

    func reviewCost() {
        guard let book else { return }
        let chosen = selectedBook(from: book)
        let drafts = QuoteSegmenter.segment(chapters: chosen.chapters)
        let quotes = drafts.filter { $0.kind == .dialogue }.map(\.text)
        let characters = drafts.reduce(0) { $0 + $1.text.count }
        let assumedCast = max(1, min(8, quotes.count) + (quotes.isEmpty ? 0 : 1))
        estimate = CostEstimator.estimate(
            speechCharacters: characters,
            quoteTexts: quotes,
            castNames: Array(repeating: "Speaker", count: assumedCast),
            chatModel: MakerPreferences.chatModel,
            speechModel: MakerPreferences.speechModel,
            provider: MakerPreferences.provider,
            elevenLabsModel: MakerPreferences.elevenLabsModel
        )
        step = .confirm
    }

    func makeAudiobook() {
        beginPaidWork(resume: false)
    }

    func cancel() {
        cancelled = true
        work?.cancel()
        progressText = "Cancelled. You can resume this book from the library."
    }

    func updateVoice(for name: String, voiceID: String) {
        voiceChoice[name] = voiceID
        checkpoint.voiceOverrides[name] = voiceID
        persistCheckpoint()
    }

    func renderAudio() {
        work = Task { await synthesize() }
    }

    private func beginPaidWork(resume: Bool) {
        guard let book else { return }
        cancelled = false
        step = .working
        progressText = "Reading the book…"
        let chosen = selectedBook(from: book)
        work = Task { await attribute(chosen, resume: resume) }
    }

    private func attribute(_ chosen: SourceBook, resume: Bool) async {
        do {
            guard let openAI = try secrets.load(account: SecretAccount.openAI), !openAI.isEmpty else {
                step = .failed("Add an OpenAI key in Settings before making an audiobook.")
                return
            }
            if MakerPreferences.provider == .elevenLabs {
                let eleven = try secrets.load(account: SecretAccount.elevenLabs)
                guard let eleven, !eleven.isEmpty else {
                    step = .failed("Add an ElevenLabs key, or switch the voice provider back to OpenAI.")
                    return
                }
            }
            if !resume || jobURL == nil {
                jobURL = try ProductionJobStore.create(book: chosen)
                checkpoint = ProductionCheckpoint(bookTitle: chosen.title)
            }
            guard let jobURL else { return }
            segments = QuoteSegmenter.segment(chapters: chosen.chapters)
            let works = QuoteWorkPlanner.works(from: segments)
            let batches = QuoteWorkPlanner.batches(works)
            progressText = works.isEmpty ? "No quoted speech. Preparing the narrator." : "Finding speakers…"
            if !works.isEmpty {
                var progress = checkpoint
                try await AttributionRunner.attribute(
                    batches: batches,
                    checkpoint: &progress,
                    client: http,
                    scheduler: WallClockDelay(),
                    apiKey: openAI,
                    model: MakerPreferences.chatModel
                )
                checkpoint = progress
                persistCheckpoint()
                try throwIfCancelled()
                let names = ["Narrator"] + uniqueSpeakers()
                progressText = "Describing the cast…"
                try await AttributionRunner.buildCast(
                    names: names,
                    checkpoint: &progress,
                    client: http,
                    scheduler: WallClockDelay(),
                    apiKey: openAI,
                    model: MakerPreferences.chatModel
                )
                checkpoint = progress
            } else {
                checkpoint.cast = [CastMember(name: "Narrator", gender: "unspecified", age: "adult", tone: "calm")]
            }
            if !checkpoint.cast.contains(where: { $0.name.compare("Narrator", options: .caseInsensitive) == .orderedSame }) {
                checkpoint.cast.insert(CastMember(name: "Narrator", gender: "unspecified", age: "adult", tone: "calm"), at: 0)
            }
            checkpoint.phase = "cast"
            persistCheckpoint()
            voiceOptions = try await voiceCatalog()
            prepareVoicesForReview()
            cast = checkpoint.cast
            step = .cast
        } catch is CancellationError {
            progressText = "Cancelled."
        } catch {
            step = .failed(error.localizedDescription)
        }
    }

    private func synthesize() async {
        guard let book, let jobURL else { return }
        step = .working
        checkpoint.phase = "speech"
        persistCheckpoint()
        do {
            guard let openAI = try secrets.load(account: SecretAccount.openAI), !openAI.isEmpty else {
                step = .failed("The OpenAI key is missing.")
                return
            }
            let provider = MakerPreferences.provider
            let voices = voiceOptions.isEmpty ? try await voiceCatalog() : voiceOptions
            let assigned = VoiceAssigner.assign(cast: checkpoint.cast, voices: voices, narratorVoiceID: voices.contains { $0.id == "alloy" } ? "alloy" : (voices.first?.id ?? "alloy"))
            var choice = assigned
            for (name, voice) in checkpoint.voiceOverrides where !voice.isEmpty {
                choice[name] = voice
            }
            let packageURL = ProductionJobStore.packageDirectory(in: jobURL)
            let clips = jobURL.appendingPathComponent("clips", isDirectory: true)
            try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
            let chapters = Dictionary(grouping: segments, by: \.chapterIndex)
            let orderedChapters = book.chapters.sorted { $0.index < $1.index }
            var manifestChapters: [ManifestChapterInput] = []
            for (offset, chapter) in orderedChapters.enumerated() {
                try throwIfCancelled()
                let chapterSegments = chapters[chapter.index] ?? []
                progressText = "Speaking \(chapter.title)"
                progressFraction = Double(offset) / Double(max(orderedChapters.count, 1))
                var inputs: [ManifestSegmentInput] = []
                var clipFiles: [URL] = []
                for segment in chapterSegments {
                    try throwIfCancelled()
                    let speaker = segment.kind == .narration ? "Narrator" : (checkpoint.attributions[segment.id] ?? "Unknown")
                    let voice = choice[speaker] ?? choice["Narrator"] ?? voices.first?.id ?? "alloy"
                    let clip = clips.appendingPathComponent(segment.id.replacingOccurrences(of: "/", with: "-") + ".m4a")
                    let duration: TimeInterval
                    if let saved = checkpoint.segmentDurations[segment.id], FileManager.default.fileExists(atPath: clip.path) {
                        duration = saved
                    } else {
                        duration = try await speak(segment.text, voice: voice, to: clip, provider: provider, openAIKey: openAI)
                        checkpoint.segmentDurations[segment.id] = duration
                        checkpoint.renderedSegmentIDs.append(segment.id)
                        persistCheckpoint()
                    }
                    clipFiles.append(clip)
                    inputs.append(ManifestSegmentInput(
                        paragraph: segment.paragraphIndex + 1,
                        kind: segment.kind,
                        speaker: speaker,
                        voice: voice,
                        spokenText: segment.text,
                        duration: duration
                    ))
                }
                let audioURL = packageURL.appendingPathComponent("audio", isDirectory: true)
                    .appendingPathComponent(String(format: "chapter-%02d.m4a", chapter.index))
                try FileManager.default.createDirectory(at: audioURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard !clipFiles.isEmpty else { continue }
                _ = try await AudioAssembler.concatenate(clipFiles, to: audioURL)
                manifestChapters.append(ManifestChapterInput(index: chapter.index, title: chapter.title, segments: inputs))
            }
            guard !manifestChapters.isEmpty else {
                throw PackageError.invalidManifest("None of the selected chapters had text to speak.")
            }
            try AudiobookManifestWriter.write(
                title: book.title,
                author: book.author,
                chapters: manifestChapters,
                to: packageURL
            )
            let imported = try library.importPackage(at: packageURL)
            checkpoint.phase = "done"
            persistCheckpoint()
            progressFraction = 1
            progressText = "Done"
            step = .done(imported.id)
        } catch is CancellationError {
            progressText = "Cancelled. Resume from the library to continue."
        } catch {
            step = .failed(error.localizedDescription)
        }
    }

    private func speak(_ text: String, voice: String, to output: URL, provider: VoiceProviderKind, openAIKey: String) async throws -> TimeInterval {
        let chunks = SpeechTextChunker.chunks(text)
        var parts: [URL] = []
        for (index, chunk) in chunks.enumerated() {
            try throwIfCancelled()
            let request: HTTPRequest
            let secret: String
            switch provider {
            case .openAI:
                secret = openAIKey
                request = OpenAIRequestBuilder.speech(
                    apiKey: openAIKey,
                    model: MakerPreferences.speechModel,
                    voice: voice,
                    text: chunk
                )
            case .elevenLabs:
                guard let eleven = try secrets.load(account: SecretAccount.elevenLabs), !eleven.isEmpty else {
                    throw PackageError.invalidManifest("The ElevenLabs key is missing.")
                }
                secret = eleven
                request = ElevenLabsRequestBuilder.speech(
                    apiKey: eleven,
                    voiceID: voice,
                    model: MakerPreferences.elevenLabsModel,
                    text: chunk
                )
            }
            let response = try await HTTPRetry.send(request, client: http, scheduler: WallClockDelay())
            try HTTPRetry.requireOK(response, secret: secret)
            let part = output.deletingLastPathComponent().appendingPathComponent("\(output.deletingPathExtension().lastPathComponent)-\(index).mp3")
            try response.body.write(to: part, options: .atomic)
            parts.append(part)
        }
        let durations = try await AudioAssembler.concatenate(parts, to: output)
        return durations.reduce(0, +)
    }

    private func voiceCatalog() async throws -> [CatalogVoice] {
        if MakerPreferences.provider == .openAI {
            return OpenAIVoiceCatalog.tts1
        }
        guard let eleven = try secrets.load(account: SecretAccount.elevenLabs), !eleven.isEmpty else {
            throw PackageError.invalidManifest("The ElevenLabs key is missing.")
        }
        let response = try await HTTPRetry.send(
            ElevenLabsRequestBuilder.listVoices(apiKey: eleven),
            client: http,
            scheduler: WallClockDelay()
        )
        try HTTPRetry.requireOK(response, secret: eleven)
        let voices = try ElevenLabsVoiceParser.parse(response.body)
        guard !voices.isEmpty else {
            throw PackageError.invalidManifest("ElevenLabs returned no voices.")
        }
        return voices
    }

    private func prepareVoicesForReview() {
        voiceOptions = MakerPreferences.provider == .openAI ? OpenAIVoiceCatalog.tts1 : voiceOptions
        let assigned = VoiceAssigner.assign(cast: checkpoint.cast, voices: voiceOptions.isEmpty ? OpenAIVoiceCatalog.tts1 : voiceOptions)
        var choice = assigned
        for (name, voice) in checkpoint.voiceOverrides { choice[name] = voice }
        voiceChoice = choice
        cast = checkpoint.cast
    }

    private func selectedBook(from book: SourceBook) -> SourceBook {
        book.selecting(indexes: IndexSet(selected))
    }

    private func uniqueSpeakers() -> [String] {
        var seen: [String] = []
        for segment in segments where segment.kind == .dialogue {
            let name = checkpoint.attributions[segment.id] ?? "Unknown"
            if !seen.contains(name) { seen.append(name) }
        }
        return seen
    }

    private func persistCheckpoint() {
        guard let jobURL else { return }
        checkpoint.voiceOverrides = voiceChoice
        try? checkpoint.save(to: ProductionJobStore.checkpointURL(in: jobURL))
    }

    private func throwIfCancelled() throws {
        if cancelled || Task.isCancelled { throw CancellationError() }
    }

    private static func parse(_ url: URL) throws -> SourceBook {
        switch url.pathExtension.lowercased() {
        case "epub":
            return try EPUBChapterParser.parse(epubURL: url)
        case "pdf":
            return try PDFChapterExtractor.extract(url: url)
        default:
            let text = try String(contentsOf: url, encoding: .utf8)
            let title = url.deletingPathExtension().lastPathComponent
            return SourceBook(
                title: title,
                author: "Unknown",
                chapters: ChapterSplitter.chapters(fromPlainText: text, fallbackTitle: title)
            )
        }
    }
}
