import Foundation

/// Published list prices used only to estimate a job before any paid call.
/// Checked 2026-11-11.
/// OpenAI: https://developers.openai.com/api/docs/pricing
/// OpenAI speech: https://developers.openai.com/api/docs/guides/text-to-speech
/// ElevenLabs: https://elevenlabs.io/pricing/api
///
/// `tts-1`, `tts-1-hd`, and `gpt-4o-mini-tts` are still on the Speech API as of
/// that date. OpenAI's speech guide says those three shut down on 2027-01-06.
public enum AudiobookPricing {
    public static let checkedOn = "2026-11-11"
    public static let openAIPricingPage = "https://developers.openai.com/api/docs/pricing"
    public static let openAISpeechGuide = "https://developers.openai.com/api/docs/guides/text-to-speech"
    public static let elevenLabsPricingPage = "https://elevenlabs.io/pricing/api"

    /// Verified on the OpenAI pricing page on the date above.
    public static let defaultChatModel = "gpt-4.1-mini"
    /// Character-priced Speech API model, so the estimate is not a guess about audio tokens.
    public static let defaultSpeechModel = "tts-1"
    public static let defaultElevenLabsModel = "eleven_multilingual_v2"

    public static let chatRatesPerMillionTokens: [String: (input: Decimal, output: Decimal)] = [
        "gpt-4.1-mini": (decimal("0.40"), decimal("1.60")),
        "gpt-4.1": (decimal("2.00"), decimal("8.00")),
        "gpt-4o-mini": (decimal("0.15"), decimal("0.60")),
        "gpt-4o": (decimal("2.50"), decimal("10.00")),
        "gpt-5-mini": (decimal("0.25"), decimal("2.00")),
        "gpt-5-nano": (decimal("0.05"), decimal("0.40")),
        "gpt-5": (decimal("1.25"), decimal("10.00")),
    ]

    /// USD per 1,000,000 characters.
    public static let openAISpeechPerMillionCharacters: [String: Decimal] = [
        "tts-1": decimal("15"),
        "tts-1-hd": decimal("30"),
    ]

    /// Text input only. Audio output is $12 / 1M tokens and is not known until synthesis.
    public static let gpt4oMiniTTSTextPerMillionTokens = decimal("0.60")
    public static let gpt4oMiniTTSAudioPerMillionTokens = decimal("12")

    /// USD per 1,000 characters.
    public static let elevenLabsPerThousandCharacters: [String: Decimal] = [
        "eleven_multilingual_v2": decimal("0.08"),
        "eleven_v3": decimal("0.08"),
        "eleven_v4": decimal("0.08"),
        "eleven_flash_v2_5": decimal("0.04"),
        "eleven_flash_v2": decimal("0.04"),
        "eleven_turbo_v2_5": decimal("0.04"),
        "eleven_turbo_v2": decimal("0.04"),
        "eleven_v4_turbo": decimal("0.04"),
    ]

    public static let attributionBatchSize = 12
    public static let attributionPromptTokens = 320
    public static let tokensPerQuoteOutput = 48
    public static let castPromptTokens = 260
    public static let tokensPerCastMemberOutput = 60

    public static func decimal(_ value: String) -> Decimal {
        Decimal(string: value) ?? 0
    }
}

public enum VoiceProviderKind: String, Codable, Sendable, CaseIterable {
    case openAI
    case elevenLabs
}

public struct CostLine: Equatable, Sendable {
    public var label: String
    public var detail: String
    public var usd: Decimal

    public init(label: String, detail: String, usd: Decimal) {
        self.label = label
        self.detail = detail
        self.usd = usd
    }
}

public struct CostEstimate: Equatable, Sendable {
    public var lines: [CostLine]
    public var notes: [String]
    public var speechCharacters: Int
    public var chatInputTokens: Int
    public var chatOutputTokens: Int

    public var usd: Decimal {
        lines.reduce(0) { $0 + $1.usd }
    }

    public init(
        lines: [CostLine],
        notes: [String],
        speechCharacters: Int,
        chatInputTokens: Int,
        chatOutputTokens: Int
    ) {
        self.lines = lines
        self.notes = notes
        self.speechCharacters = speechCharacters
        self.chatInputTokens = chatInputTokens
        self.chatOutputTokens = chatOutputTokens
    }
}

public enum CostEstimator {
    /// Rough English token count. This is an estimate, not the provider's tokenizer.
    public static func estimatedTokens(for text: String) -> Int {
        let count = text.unicodeScalars.count
        if count == 0 { return 0 }
        return max(1, (count + 3) / 4)
    }

    public static func estimate(
        speechCharacters: Int,
        quoteTexts: [String],
        castNames: [String],
        chatModel: String,
        speechModel: String,
        provider: VoiceProviderKind,
        elevenLabsModel: String
    ) -> CostEstimate {
        let quoteCount = quoteTexts.count
        let batches = quoteCount == 0 ? 0 : (quoteCount + AudiobookPricing.attributionBatchSize - 1) / AudiobookPricing.attributionBatchSize
        let quoteTokens = quoteTexts.reduce(0) { $0 + estimatedTokens(for: $1) }
        let nameTokens = castNames.reduce(0) { $0 + estimatedTokens(for: $1) }
        let castCalls = quoteCount == 0 ? 0 : 1
        let inputTokens = batches * AudiobookPricing.attributionPromptTokens
            + quoteTokens
            + castCalls * (AudiobookPricing.castPromptTokens + nameTokens)
        let outputTokens = quoteCount * AudiobookPricing.tokensPerQuoteOutput
            + castCalls * max(castNames.count, 1) * AudiobookPricing.tokensPerCastMemberOutput

        var lines: [CostLine] = []
        var notes = [
            "Prices checked \(AudiobookPricing.checkedOn). This is an estimate, not a bill.",
            "Chat tokens are estimated at about 4 characters each.",
        ]

        let rates = AudiobookPricing.chatRatesPerMillionTokens[chatModel]
            ?? AudiobookPricing.chatRatesPerMillionTokens[AudiobookPricing.defaultChatModel]!
        if AudiobookPricing.chatRatesPerMillionTokens[chatModel] == nil {
            notes.append("\(chatModel) is not in the price table, so chat is priced as \(AudiobookPricing.defaultChatModel).")
        }
        let chatUSD = perMillion(Decimal(inputTokens), rate: rates.input) + perMillion(Decimal(outputTokens), rate: rates.output)
        if quoteCount > 0 {
            lines.append(CostLine(
                label: "Speaker attribution",
                detail: "\(chatModel), about \(inputTokens) input and \(outputTokens) output tokens",
                usd: chatUSD
            ))
        }

        switch provider {
        case .openAI:
            if let perMillionCharacters = AudiobookPricing.openAISpeechPerMillionCharacters[speechModel] {
                let speechUSD = perMillion(Decimal(speechCharacters), rate: perMillionCharacters)
                lines.append(CostLine(
                    label: "Speech",
                    detail: "\(speechModel), \(speechCharacters) characters",
                    usd: speechUSD
                ))
            } else if speechModel == "gpt-4o-mini-tts" {
                let textTokens = estimatedTokens(for: String(repeating: "a", count: max(speechCharacters, 0)))
                let textUSD = perMillion(Decimal(speechCharacters == 0 ? 0 : textTokens), rate: AudiobookPricing.gpt4oMiniTTSTextPerMillionTokens)
                lines.append(CostLine(
                    label: "Speech text input",
                    detail: "gpt-4o-mini-tts, about \(textTokens) text tokens",
                    usd: textUSD
                ))
                notes.append("gpt-4o-mini-tts also bills audio output at $12 per 1M tokens. That amount is not known until the audio exists, so it is not included.")
            } else {
                notes.append("\(speechModel) is not in the speech price table, so speech was not priced.")
            }
        case .elevenLabs:
            let perThousand = AudiobookPricing.elevenLabsPerThousandCharacters[elevenLabsModel]
                ?? AudiobookPricing.elevenLabsPerThousandCharacters[AudiobookPricing.defaultElevenLabsModel]!
            if AudiobookPricing.elevenLabsPerThousandCharacters[elevenLabsModel] == nil {
                notes.append("\(elevenLabsModel) is not in the price table, so speech is priced as \(AudiobookPricing.defaultElevenLabsModel).")
            }
            let speechUSD = Decimal(speechCharacters) * perThousand / Decimal(1000)
            lines.append(CostLine(
                label: "Speech",
                detail: "\(elevenLabsModel), \(speechCharacters) characters",
                usd: speechUSD
            ))
        }

        return CostEstimate(
            lines: lines,
            notes: notes,
            speechCharacters: speechCharacters,
            chatInputTokens: inputTokens,
            chatOutputTokens: outputTokens
        )
    }

    private static func perMillion(_ amount: Decimal, rate: Decimal) -> Decimal {
        amount * rate / Decimal(1_000_000)
    }
}
