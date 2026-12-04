import FluidAudio
import Foundation

/// Which recognizer to run. All of them run on the Neural Engine through FluidAudio.
public enum ModelChoice: String, CaseIterable, Codable, Sendable {
    case parakeetV2 = "parakeet-v2"
    case parakeetUltra = "parakeet-ultra"
    case unified = "parakeet-unified"

    /// The models offered in Settings (the others are for benchmarks).
    public static let offered: [ModelChoice] = [.parakeetUltra, .parakeetV2]

    /// Rough download size, for the setup window.
    public var downloadMB: Int {
        switch self {
        case .parakeetUltra: return 600
        case .parakeetV2: return 450
        default: return 450
        }
    }

    public var displayName: String {
        switch self {
        case .parakeetV2: return "Parakeet v2 (English)"
        case .parakeetUltra: return "Parakeet Ultra"
        case .unified: return "Parakeet Unified"
        }
    }

    var tdtVersion: AsrModelVersion? {
        switch self {
        case .parakeetV2: return .v2
        case .parakeetUltra: return .ultra
        case .unified: return nil
        }
    }
}

public struct Transcript: Sendable {
    public var text: String
    public var seconds: Double  // compute time
    public var vocabularyReplacements: Int = 0
    /// Per-token times from the recognizer (Parakeet TDT only), for test tools.
    public var tokens: [TokenTiming] = []
}

/// One loaded recognizer (plus optional word-list boosting). An actor, so calls never overlap.
public actor SpeechEngine {
    public let model: ModelChoice
    private var tdtModels: AsrModels?
    private var tdt: AsrManager?
    private var unified: UnifiedAsrManager?
    private var vocab: VocabularyBoostingSession?

    private init(model: ModelChoice) {
        self.model = model
    }

    /// Download (first time only) and load a model. `progress`: the download's fraction done, 0...1.
    public static func load(_ model: ModelChoice, progress: (@Sendable (Double) -> Void)? = nil) async throws -> SpeechEngine {
        let engine = SpeechEngine(model: model)
        try await engine.loadModels(progress: progress)
        return engine
    }

    /// The model's files are already on this Mac (loading it won't download anything).
    public static func isDownloaded(_ model: ModelChoice) -> Bool {
        guard let v = model.tdtVersion else { return false }
        return AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: v), version: v)
    }

    /// The small model behind dictionary boosting (about 100 MB), fetched ahead so it's there offline.
    public static var vocabularyModelDownloaded: Bool {
        CtcModels.modelsExist(at: CtcModels.defaultCacheDirectory())
    }

    public static func downloadVocabularyModel(progress: (@Sendable (Double) -> Void)? = nil) async throws {
        _ = try await CtcModels.download(progressHandler: { p in progress?(p.fractionCompleted) })
    }

    private func loadModels(progress: (@Sendable (Double) -> Void)?) async throws {
        if let version = model.tdtVersion {
            let models = try await AsrModels.downloadAndLoad(
                version: version, progressHandler: { p in progress?(p.fractionCompleted) })
            let config = ASRConfig(
                tdtConfig: TdtConfig(blankId: version.blankId),
                encoderHiddenSize: version.encoderHiddenSize
            )
            let manager = AsrManager(config: config)
            try await manager.loadModels(models)
            tdtModels = models
            tdt = manager
        } else {
            let manager = UnifiedAsrManager()
            try await manager.loadModels()
            unified = manager
        }
        // Warm the Neural Engine so the first real dictation is not the slow one.
        _ = try? await transcribe([Float](repeating: 0, count: 16_000))
    }

    /// Turn on word-list boosting (names and jargon). Only for the TDT models.
    public func setVocabulary(_ terms: [WordListEntry]) async throws {
        guard tdt != nil else { return }
        let boostable = terms.filter { $0.boost }
        guard !boostable.isEmpty else {
            vocab = nil
            return
        }
        let context = CustomVocabularyContext(
            terms: boostable.map {
                CustomVocabularyTerm(text: $0.output, aliases: $0.spokenForms.isEmpty ? nil : $0.spokenForms)
            })
        let ctc = try await CtcModels.downloadAndLoad()
        // Conservative settings from FluidAudio's own dictation tests: replace only on strong evidence.
        vocab = try await VocabularyBoostingSession(
            vocabulary: context, ctcModels: ctc,
            thresholds: .init(cbw: 0, minSimilarity: 0.7))
    }

    public var hasVocabulary: Bool { vocab != nil }

    public func transcribe(_ samples: [Float], boost: Bool = true) async throws -> Transcript {
        let t0 = Date()
        // Parakeet needs about a second of context; pad short phrases with silence.
        var audio = samples
        if audio.count < 16_000 {
            audio += [Float](repeating: 0, count: 16_000 - audio.count)
        }
        if let tdt, let tdtModels {
            try await tdt.loadModels(tdtModels)  // cheap: re-attaches the loaded CoreML models
            var state = TdtDecoderState.make(decoderLayers: await tdt.decoderLayerCount)
            let result = try await tdt.transcribe(audio, decoderState: &state)
            var text = result.text
            var replaced = 0
            if boost, let vocab, let timings = result.tokenTimings, !timings.isEmpty {
                if vocab.hasCTCRescoringCandidates(text: text, tokenTimings: timings),
                    let out = await vocab.rescore(text: text, tokenTimings: timings, audioSamples: audio),
                    out.wasModified
                {
                    text = out.text
                    replaced = out.replacements.filter { $0.shouldReplace }.count
                }
            }
            return Transcript(text: text, seconds: Date().timeIntervalSince(t0), vocabularyReplacements: replaced,
                              tokens: result.tokenTimings ?? [])
        }
        if let unified {
            let text = try await unified.transcribe(audio)
            return Transcript(text: text, seconds: Date().timeIntervalSince(t0))
        }
        throw NSError(domain: "yaptype", code: 1, userInfo: [NSLocalizedDescriptionKey: "model not loaded"])
    }
}
