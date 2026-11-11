import AudiobookStudioCore
import XCTest

final class AttributionAndCostTests: XCTestCase {
    func testQuoteSegmentationSeparatesNarrationAndDialogue() {
        let paragraph = "“My dear Mr. Bennet,” said his lady to him one day, “have you heard that Netherfield Park is let at last?”"
        let segments = QuoteSegmenter.segment(paragraphs: [paragraph])
        XCTAssertEqual(segments.map(\.kind), [.dialogue, .narration, .dialogue])
        XCTAssertEqual(segments.map(\.text), [
            "My dear Mr. Bennet,",
            "said his lady to him one day,",
            "have you heard that Netherfield Park is let at last?",
        ])
        XCTAssertEqual(segments.map(\.id), ["p0-q0", "p0-n0", "p0-q1"])
    }

    func testAttributionParserReadsJSONAndChatWrappers() throws {
        let direct = Data(#"{"quotes":[{"id":"p0-q0","speaker":"Mrs. Bennet"}],"extra":true}"#.utf8)
        XCTAssertEqual(try AttributionParser.quotes(from: direct), [QuoteAttribution(id: "p0-q0", speaker: "Mrs. Bennet")])

        let wrapped = Data(#"""
        {"choices":[{"message":{"role":"assistant","content":"```json\n{\"quotes\":[{\"id\":\"p1-q0\",\"speaker\":\"Mr. Bennet\"}]}\n```"}}]}
        """#.utf8)
        XCTAssertEqual(try AttributionParser.quotes(from: wrapped).first?.speaker, "Mr. Bennet")

        let cast = Data(#"{"cast":[{"name":"Narrator","gender":"unspecified","age":"adult","tone":"calm"},{"name":"Mrs. Bennet","gender":"female","age":"older","tone":"anxious"}]}"#.utf8)
        let members = try AttributionParser.cast(from: cast)
        XCTAssertEqual(members.map(\.name), ["Narrator", "Mrs. Bennet"])
        XCTAssertEqual(members[1].tone, "anxious")
    }

    func testCostMathUsesThePublishedRates() {
        let estimate = CostEstimator.estimate(
            speechCharacters: 1_000_000,
            quoteTexts: Array(repeating: "Hello there", count: 12),
            castNames: ["Narrator", "Mrs. Bennet"],
            chatModel: "gpt-4.1-mini",
            speechModel: "tts-1",
            provider: .openAI,
            elevenLabsModel: "eleven_multilingual_v2"
        )
        let speech = estimate.lines.first { $0.label == "Speech" }
        XCTAssertEqual(speech?.usd, Decimal(string: "15"))
        XCTAssertEqual(estimate.speechCharacters, 1_000_000)
        XCTAssertGreaterThan(estimate.chatInputTokens, 0)
        let chat = estimate.lines.first { $0.label == "Speaker attribution" }!
        let expectedChat = Decimal(estimate.chatInputTokens) * Decimal(string: "0.40")! / Decimal(1_000_000)
            + Decimal(estimate.chatOutputTokens) * Decimal(string: "1.60")! / Decimal(1_000_000)
        XCTAssertEqual(chat.usd, expectedChat)

        let eleven = CostEstimator.estimate(
            speechCharacters: 1000,
            quoteTexts: [],
            castNames: [],
            chatModel: "gpt-4.1-mini",
            speechModel: "tts-1",
            provider: .elevenLabs,
            elevenLabsModel: "eleven_multilingual_v2"
        )
        XCTAssertEqual(eleven.lines.first?.usd, Decimal(string: "0.08"))
        XCTAssertEqual(eleven.chatInputTokens, 0)
    }

    func testVoiceAssignmentKeepsTheNarratorDistinctAndStable() {
        let cast = [
            CastMember(name: "Mrs. Bennet", gender: "female", age: "older", tone: "anxious"),
            CastMember(name: "Mr. Bennet", gender: "male", age: "older", tone: "dry"),
            CastMember(name: "Narrator", gender: "unspecified", age: "adult", tone: "calm"),
        ]
        let first = VoiceAssigner.assign(cast: cast, voices: OpenAIVoiceCatalog.tts1)
        let second = VoiceAssigner.assign(cast: cast, voices: OpenAIVoiceCatalog.tts1)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first["Narrator"], "alloy")
        XCTAssertNotEqual(first["Mrs. Bennet"], "alloy")
        XCTAssertNotEqual(first["Mr. Bennet"], first["Mrs. Bennet"])
    }

    func testManifestWriterRoundTripsThroughThePackageLoader() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let chapter = ManifestChapterInput(
            index: 1,
            title: "Chapter I",
            segments: [
                ManifestSegmentInput(paragraph: 1, kind: .narration, speaker: "Narrator", voice: "alloy", spokenText: "It is a truth.", duration: 1.5),
                ManifestSegmentInput(paragraph: 2, kind: .dialogue, speaker: "Mrs. Bennet", voice: "shimmer", spokenText: "My dear Mr. Bennet,", duration: 2),
            ]
        )
        try AudiobookManifestWriter.write(title: "Pride and Prejudice", author: "Jane Austen", chapters: [chapter], to: root)
        try Data([0x49, 0x44, 0x33]).write(to: root.appendingPathComponent("audio").appendingPathComponent("chapter-01.m4a"))
        let parsed = try PackageLoader.load(from: root)
        XCTAssertEqual(parsed.title, "Pride and Prejudice")
        XCTAssertEqual(parsed.chapters[0].duration, 3.5, accuracy: 0.001)
        XCTAssertEqual(parsed.chapters[0].segments[1].kind, .dialogue)
        XCTAssertEqual(parsed.chapters[0].segments[1].speaker, "Mrs. Bennet")
        XCTAssertEqual(parsed.chapters[0].segments[1].spokenText, "My dear Mr. Bennet,")
        XCTAssertEqual(parsed.chapters[0].segments[0].start, 0, accuracy: 0.001)
        XCTAssertEqual(parsed.chapters[0].segments[1].start, 1.5, accuracy: 0.001)
    }

    func testRequestsKeepTheSecretOutOfTheBodyAndRetryTransientFailures() async throws {
        let secret = "fixture-secret"
        let request = OpenAIRequestBuilder.speech(apiKey: secret, model: "tts-1", voice: "alloy", text: "Hello")
        XCTAssertEqual(request.headers["Authorization"], "Bearer \(secret)")
        let body = String(data: request.body ?? Data(), encoding: .utf8) ?? ""
        XCTAssertFalse(body.contains(secret))
        XCTAssertEqual(
            SecretRedaction.redacted("rejected fixture-secret", secret: secret),
            "rejected [redacted]"
        )

        let client = ScriptedHTTPClient(results: [
            .success(HTTPResponse(statusCode: 500, body: Data("no".utf8))),
            .success(HTTPResponse(statusCode: 429, body: Data("later".utf8))),
            .success(HTTPResponse(statusCode: 200, body: Data(#"{"quotes":[]}"#.utf8))),
        ])
        let response = try await HTTPRetry.send(request, client: client, scheduler: ImmediateDelay(), attempts: 4)
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(client.requests.count, 3)

        let unauthorized = ScriptedHTTPClient(results: [
            .success(HTTPResponse(statusCode: 401, body: Data("no".utf8))),
        ])
        let denied = try await HTTPRetry.send(request, client: unauthorized, scheduler: ImmediateDelay(), attempts: 4)
        XCTAssertEqual(denied.statusCode, 401)
        XCTAssertEqual(unauthorized.requests.count, 1)
    }

    func testAttributionResumesAfterASavedCheckpoint() async throws {
        let works = [
            QuoteWork(id: "p0-q0", text: "Hello", context: ""),
            QuoteWork(id: "p1-q0", text: "Goodbye", context: ""),
        ]
        let batches = QuoteWorkPlanner.batches(works, size: 1)
        let client = ScriptedHTTPClient(results: [
            .success(HTTPResponse(statusCode: 200, body: Data(#"{"quotes":[{"id":"p0-q0","speaker":"Mrs. Bennet"}]}"#.utf8))),
            .success(HTTPResponse(statusCode: 200, body: Data(#"{"quotes":[{"id":"p1-q0","speaker":"Mr. Bennet"}]}"#.utf8))),
        ])
        var checkpoint = ProductionCheckpoint(bookTitle: "Pride and Prejudice")
        try await AttributionRunner.attribute(
            batches: batches,
            checkpoint: &checkpoint,
            client: client,
            scheduler: ImmediateDelay(),
            apiKey: "fixture-secret",
            model: "gpt-4.1-mini"
        )
        XCTAssertEqual(checkpoint.attributions["p0-q0"], "Mrs. Bennet")
        XCTAssertEqual(checkpoint.completedBatches, 2)

        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("checkpoint.json")
        checkpoint.completedBatches = 1
        checkpoint.attributions = ["p0-q0": "Mrs. Bennet"]
        try checkpoint.save(to: url)
        var resumed = try XCTUnwrap(ProductionCheckpoint.load(from: url))
        let second = ScriptedHTTPClient(results: [
            .success(HTTPResponse(statusCode: 200, body: Data(#"{"quotes":[{"id":"p1-q0","speaker":"Mr. Bennet"}]}"#.utf8))),
        ])
        try await AttributionRunner.attribute(
            batches: batches,
            checkpoint: &resumed,
            client: second,
            scheduler: ImmediateDelay(),
            apiKey: "fixture-secret",
            model: "gpt-4.1-mini"
        )
        XCTAssertEqual(second.requests.count, 1)
        XCTAssertEqual(resumed.attributions["p1-q0"], "Mr. Bennet")
        let sent = String(data: second.requests[0].body ?? Data(), encoding: .utf8) ?? ""
        XCTAssertFalse(sent.contains("fixture-secret"))
    }
}

final class ScriptedHTTPClient: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Result<HTTPResponse, Error>]
    private(set) var requests: [HTTPRequest] = []

    init(results: [Result<HTTPResponse, Error>]) {
        self.results = results
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.lock()
        requests.append(request)
        let result = results.removeFirst()
        lock.unlock()
        return try result.get()
    }
}
