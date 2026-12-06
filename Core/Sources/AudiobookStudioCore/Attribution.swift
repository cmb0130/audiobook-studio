import Foundation

public struct QuoteAttribution: Equatable, Sendable {
    public var id: String
    public var speaker: String

    public init(id: String, speaker: String) {
        self.id = id
        self.speaker = speaker
    }
}

public struct CastMember: Codable, Equatable, Sendable {
    public var name: String
    public var gender: String
    public var age: String
    public var tone: String

    public init(name: String, gender: String, age: String, tone: String) {
        self.name = name
        self.gender = gender
        self.age = age
        self.tone = tone
    }
}

public enum AttributionParser {
    public static func quotes(from data: Data) throws -> [QuoteAttribution] {
        let object = try jsonObject(from: data)
        let rows = array(named: "quotes", in: object) ?? array(named: "attributions", in: object)
        guard let rows else {
            throw PackageError.invalidManifest("The attribution response has no quotes.")
        }
        return rows.compactMap { row in
            guard let id = string(named: "id", in: row), let speaker = string(named: "speaker", in: row) else { return nil }
            let trimmed = speaker.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !trimmed.isEmpty else { return nil }
            return QuoteAttribution(id: id, speaker: trimmed)
        }
    }

    public static func cast(from data: Data) throws -> [CastMember] {
        let object = try jsonObject(from: data)
        guard let rows = array(named: "cast", in: object) else {
            throw PackageError.invalidManifest("The cast response has no cast list.")
        }
        return rows.compactMap { row in
            guard let name = string(named: "name", in: row) else { return nil }
            return CastMember(
                name: name,
                gender: string(named: "gender", in: row) ?? "unspecified",
                age: string(named: "age", in: row) ?? "adult",
                tone: string(named: "tone", in: row) ?? "neutral"
            )
        }
    }

    private static func jsonObject(from data: Data) throws -> [String: Any] {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if object["quotes"] != nil || object["cast"] != nil || object["attributions"] != nil {
                return object
            }
            if let content = chatContent(in: object), let inner = content.data(using: .utf8) {
                return try jsonObject(from: inner)
            }
        }
        let text = stripFences(String(data: data, encoding: .utf8) ?? "")
        guard let inner = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: inner) as? [String: Any] else {
            throw PackageError.invalidManifest("The model response was not JSON.")
        }
        return object
    }

    private static func chatContent(in object: [String: Any]) -> String? {
        guard let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else { return nil }
        return message["content"] as? String
    }

    private static func stripFences(_ text: String) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("```") {
            if let newline = trimmed.firstIndex(of: "\n") {
                trimmed = String(trimmed[trimmed.index(after: newline)...])
            }
            if let fence = trimmed.range(of: "```", options: .backwards) {
                trimmed = String(trimmed[..<fence.lowerBound])
            }
        }
        return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func array(named name: String, in object: [String: Any]) -> [[String: Any]]? {
        object[name] as? [[String: Any]]
    }

    private static func string(named name: String, in object: [String: Any]) -> String? {
        if let value = object[name] as? String { return value }
        if let value = object[name] as? NSNumber { return value.stringValue }
        return nil
    }
}

public struct QuoteWork: Equatable, Sendable {
    public var id: String
    public var text: String
    public var context: String

    public init(id: String, text: String, context: String) {
        self.id = id
        self.text = text
        self.context = context
    }
}

public enum QuoteWorkPlanner {
    public static func works(from segments: [SpokenSegmentDraft]) -> [QuoteWork] {
        segments.enumerated().compactMap { index, segment in
            guard segment.kind == .dialogue else { return nil }
            let context = segments[..<index].reversed().first { $0.paragraphIndex == segment.paragraphIndex && $0.kind == .narration }?.text ?? ""
            return QuoteWork(id: segment.id, text: segment.text, context: String(context.prefix(180)))
        }
    }

    public static func batches(_ works: [QuoteWork], size: Int = AudiobookPricing.attributionBatchSize) -> [[QuoteWork]] {
        guard size > 0 else { return works.isEmpty ? [] : [works] }
        var batches: [[QuoteWork]] = []
        var index = 0
        while index < works.count {
            let end = min(index + size, works.count)
            batches.append(Array(works[index..<end]))
            index = end
        }
        return batches
    }
}

public struct ProductionCheckpoint: Codable, Equatable, Sendable {
    public var bookTitle: String
    public var phase: String
    public var completedBatches: Int
    public var attributions: [String: String]
    public var cast: [CastMember]
    public var voiceOverrides: [String: String]
    public var renderedSegmentIDs: [String]
    public var segmentDurations: [String: Double]

    public init(
        bookTitle: String,
        phase: String = "ready",
        completedBatches: Int = 0,
        attributions: [String: String] = [:],
        cast: [CastMember] = [],
        voiceOverrides: [String: String] = [:],
        renderedSegmentIDs: [String] = [],
        segmentDurations: [String: Double] = [:]
    ) {
        self.bookTitle = bookTitle
        self.phase = phase
        self.completedBatches = completedBatches
        self.attributions = attributions
        self.cast = cast
        self.voiceOverrides = voiceOverrides
        self.renderedSegmentIDs = renderedSegmentIDs
        self.segmentDurations = segmentDurations
    }

    public func save(to url: URL) throws {
        let data = try JSONEncoder.pretty.encode(self)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    public static func load(from url: URL) -> ProductionCheckpoint? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ProductionCheckpoint.self, from: data)
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

public struct OpenAIChatBody: Equatable {
    public var model: String
    public var userText: String
}

public enum OpenAIRequestBuilder {
    public static func chat(apiKey: String, model: String, userText: String) -> HTTPRequest {
        let payload: [String: Any] = [
            "model": model,
            "temperature": 0,
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": "Reply with JSON only."],
                ["role": "user", "content": userText],
            ],
        ]
        let body = try? JSONSerialization.data(withJSONObject: payload)
        return HTTPRequest(
            method: "POST",
            url: URL(string: "https://api.openai.com/v1/chat/completions")!,
            headers: [
                "Authorization": "Bearer \(apiKey)",
                "Content-Type": "application/json",
            ],
            body: body
        )
    }

    public static func speech(apiKey: String, model: String, voice: String, text: String) -> HTTPRequest {
        let payload: [String: Any] = [
            "model": model,
            "voice": voice,
            "input": text,
            "response_format": "mp3",
        ]
        let body = try? JSONSerialization.data(withJSONObject: payload)
        return HTTPRequest(
            method: "POST",
            url: URL(string: "https://api.openai.com/v1/audio/speech")!,
            headers: [
                "Authorization": "Bearer \(apiKey)",
                "Content-Type": "application/json",
            ],
            body: body
        )
    }

    public static func listModels(apiKey: String) -> HTTPRequest {
        HTTPRequest(
            method: "GET",
            url: URL(string: "https://api.openai.com/v1/models")!,
            headers: ["Authorization": "Bearer \(apiKey)"],
            body: nil
        )
    }

    public static func attributionPrompt(batch: [QuoteWork]) -> String {
        let lines = batch.map { work in
            "id: \(work.id)\ncontext: \(work.context)\nquote: \(work.text)"
        }.joined(separator: "\n\n")
        return """
        Name the speaker of each quoted line from this book. Use a short proper name. \
        If the speaker is unclear, use Unknown. Return JSON: {"quotes":[{"id":"...","speaker":"..."}]}
        \(lines)
        """
    }

    public static func castPrompt(names: [String]) -> String {
        """
        Describe this audiobook cast. Return JSON: {"cast":[{"name":"...","gender":"female|male|unspecified","age":"young|adult|older","tone":"a short tone"}]}
        Include every name, and include Narrator.
        Names: \(names.joined(separator: ", "))
        """
    }
}

public enum AttributionRunner {
    public static func attribute(
        batches: [[QuoteWork]],
        checkpoint: inout ProductionCheckpoint,
        client: HTTPClient,
        scheduler: DelayScheduler,
        apiKey: String,
        model: String
    ) async throws {
        checkpoint.phase = "attributing"
        for (index, batch) in batches.enumerated() where index >= checkpoint.completedBatches {
            let request = OpenAIRequestBuilder.chat(
                apiKey: apiKey,
                model: model,
                userText: OpenAIRequestBuilder.attributionPrompt(batch: batch)
            )
            let response = try await HTTPRetry.send(request, client: client, scheduler: scheduler)
            try HTTPRetry.requireOK(response, secret: apiKey)
            let quotes = try AttributionParser.quotes(from: response.body)
            for quote in quotes {
                checkpoint.attributions[quote.id] = quote.speaker
            }
            checkpoint.completedBatches = index + 1
        }
    }

    public static func buildCast(
        names: [String],
        checkpoint: inout ProductionCheckpoint,
        client: HTTPClient,
        scheduler: DelayScheduler,
        apiKey: String,
        model: String
    ) async throws {
        if !checkpoint.cast.isEmpty { return }
        let request = OpenAIRequestBuilder.chat(
            apiKey: apiKey,
            model: model,
            userText: OpenAIRequestBuilder.castPrompt(names: names)
        )
        let response = try await HTTPRetry.send(request, client: client, scheduler: scheduler)
        try HTTPRetry.requireOK(response, secret: apiKey)
        checkpoint.cast = try AttributionParser.cast(from: response.body)
        checkpoint.phase = "cast"
    }
}
