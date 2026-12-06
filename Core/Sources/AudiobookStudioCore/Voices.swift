import Foundation

public struct CatalogVoice: Equatable, Sendable {
    public var id: String
    public var name: String
    public var gender: String
    public var age: String
    public var tones: [String]

    public init(id: String, name: String, gender: String, age: String, tones: [String]) {
        self.id = id
        self.name = name
        self.gender = gender
        self.age = age
        self.tones = tones
    }
}

public enum OpenAIVoiceCatalog {
    /// Voices `tts-1` accepts, from the OpenAI speech guide checked 2026-11-11.
    public static let tts1: [CatalogVoice] = [
        CatalogVoice(id: "alloy", name: "Alloy", gender: "unspecified", age: "adult", tones: ["neutral", "clear"]),
        CatalogVoice(id: "ash", name: "Ash", gender: "male", age: "adult", tones: ["calm"]),
        CatalogVoice(id: "coral", name: "Coral", gender: "female", age: "adult", tones: ["warm", "bright"]),
        CatalogVoice(id: "echo", name: "Echo", gender: "male", age: "young", tones: ["bright"]),
        CatalogVoice(id: "fable", name: "Fable", gender: "male", age: "older", tones: ["storytelling", "warm"]),
        CatalogVoice(id: "nova", name: "Nova", gender: "female", age: "young", tones: ["bright"]),
        CatalogVoice(id: "onyx", name: "Onyx", gender: "male", age: "adult", tones: ["deep", "firm"]),
        CatalogVoice(id: "sage", name: "Sage", gender: "female", age: "older", tones: ["calm"]),
        CatalogVoice(id: "shimmer", name: "Shimmer", gender: "female", age: "adult", tones: ["warm", "anxious"]),
    ]

    public static let narratorVoiceID = "alloy"
}

public enum VoiceAssigner {
    public static func assign(
        cast: [CastMember],
        voices: [CatalogVoice],
        narratorVoiceID: String = OpenAIVoiceCatalog.narratorVoiceID
    ) -> [String: String] {
        guard !voices.isEmpty else { return [:] }
        var used: [String: Int] = [:]
        var assignments: [String: String] = [:]
        let ordered = cast.sorted { lhs, rhs in
            let leftNarrator = lhs.name.compare("Narrator", options: .caseInsensitive) == .orderedSame
            let rightNarrator = rhs.name.compare("Narrator", options: .caseInsensitive) == .orderedSame
            if leftNarrator != rightNarrator { return leftNarrator }
            return lhs.name < rhs.name
        }
        for member in ordered {
            let isNarrator = member.name.compare("Narrator", options: .caseInsensitive) == .orderedSame
            if isNarrator, voices.contains(where: { $0.id == narratorVoiceID }) {
                assignments[member.name] = narratorVoiceID
                used[narratorVoiceID, default: 0] += 1
                continue
            }
            let ranked = voices.sorted { lhs, rhs in
                score(member, lhs, used: used, avoid: narratorVoiceID) > score(member, rhs, used: used, avoid: narratorVoiceID)
            }
            let choice = ranked.first ?? voices[0]
            assignments[member.name] = choice.id
            used[choice.id, default: 0] += 1
        }
        return assignments
    }

    private static func score(_ member: CastMember, _ voice: CatalogVoice, used: [String: Int], avoid: String) -> Int {
        var value = 0
        if normalize(member.gender) == normalize(voice.gender) { value += 4 }
        if normalize(member.age) == normalize(voice.age) { value += 2 }
        let tone = normalize(member.tone)
        if voice.tones.contains(where: { normalize($0) == tone || tone.contains(normalize($0)) }) {
            value += 2
        }
        if voice.id == avoid { value -= 6 }
        value -= (used[voice.id] ?? 0) * 3
        return value
    }

    private static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

public enum ElevenLabsVoiceParser {
    public static func parse(_ data: Data) throws -> [CatalogVoice] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PackageError.invalidManifest("The voice list was not JSON.")
        }
        let rows = (object["voices"] as? [[String: Any]]) ?? []
        return rows.compactMap { row in
            let id = (row["voice_id"] as? String) ?? (row["voiceId"] as? String)
            guard let id, !id.isEmpty else { return nil }
            let name = (row["name"] as? String) ?? id
            let labels = row["labels"] as? [String: String] ?? [:]
            let description = labels["description"] ?? labels["use_case"] ?? ""
            return CatalogVoice(
                id: id,
                name: name,
                gender: labels["gender"] ?? "unspecified",
                age: labels["age"] ?? "adult",
                tones: description.split(separator: " ").map { String($0).lowercased() }
            )
        }
    }
}

public enum ElevenLabsRequestBuilder {
    public static func listVoices(apiKey: String) -> HTTPRequest {
        HTTPRequest(
            method: "GET",
            url: URL(string: "https://api.elevenlabs.io/v2/voices?page_size=100")!,
            headers: ["xi-api-key": apiKey],
            body: nil
        )
    }

    public static func listModels(apiKey: String) -> HTTPRequest {
        HTTPRequest(
            method: "GET",
            url: URL(string: "https://api.elevenlabs.io/v1/models")!,
            headers: ["xi-api-key": apiKey],
            body: nil
        )
    }

    public static func speech(apiKey: String, voiceID: String, model: String, text: String) -> HTTPRequest {
        let allowed = CharacterSet.urlPathAllowed
        let encoded = voiceID.addingPercentEncoding(withAllowedCharacters: allowed) ?? voiceID
        let payload: [String: Any] = [
            "text": text,
            "model_id": model,
        ]
        let body = try? JSONSerialization.data(withJSONObject: payload)
        return HTTPRequest(
            method: "POST",
            url: URL(string: "https://api.elevenlabs.io/v1/text-to-speech/\(encoded)")!,
            headers: [
                "xi-api-key": apiKey,
                "Content-Type": "application/json",
                "Accept": "audio/mpeg",
            ],
            body: body
        )
    }
}
