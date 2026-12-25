import Foundation
import CryptoKit

/// Calibration v1 deliberately enrolls only the two exact, already-shipped recognizers
/// with compatible complete-file routes. New engines require qualification and an adapter.
public enum AdaptiveASREngine: String, Codable, CaseIterable, Sendable {
    case tinyEast, whisper
    public var name: String { self == .tinyEast ? "TinyASR" : "Whisper" }
    public var modelID: String { self == .tinyEast ? TinyASRPack.east.id : ModelDescriptor.turbo.id }
    public var digest: String { self == .tinyEast ? TinyASRPack.east.sha256 : ModelDescriptor.turbo.sha256 }
    public func matches(_ url: URL) -> Bool {
        url.isFileURL && url.lastPathComponent == modelID + (self == .whisper ? ".bin" : "")
    }
}
public struct AdaptiveASRKey: Codable, Equatable, Sendable {
    public let language: SpeechLanguage
    public let platformClass: String
    public let appVersion: String
    public let modelIdentity: String
    public let settingsIdentity: String
    public let corpus: String
    public let policy: Int
    public init(language: SpeechLanguage, platformClass: String, appVersion: String, settingsIdentity: String) {
        self.language = language; self.platformClass = platformClass; self.appVersion = appVersion
        self.settingsIdentity = settingsIdentity; corpus = AdaptiveASRCorpus.digest
        modelIdentity = AdaptiveASREngine.allCases.map { $0.modelID + ":" + $0.digest }.joined(separator: "|")
            + "|tiny-api10-39021c5|whisper-apple-927cfce"
        policy = AdaptiveASRPolicy.revision
    }
}
public struct AdaptiveASRScore: Codable, Equatable, Sendable {
    public let engine: AdaptiveASREngine
    public let referenceWords: Int
    public let wordErrors: Int
    public let completed: Int
    public let criticalFailures: Int
    /// First process-local model initialization may include one-time Metal compilation.
    public let initialLoadSeconds: Double
    /// Re-create the same context after an actual decode/unload. Use this repeat
    /// cost for recurring Auto turns rather than perpetuating one-time compilation.
    public let coldSeconds: Double
    public let medianSeconds: Double
    public let worstSeconds: Double
    public init(engine: AdaptiveASREngine, referenceWords: Int, wordErrors: Int, completed: Int,
                criticalFailures: Int, coldSeconds: Double, medianSeconds: Double, worstSeconds: Double, initialLoadSeconds: Double? = nil) {
        self.engine = engine; self.referenceWords = referenceWords; self.wordErrors = wordErrors
        self.completed = completed; self.criticalFailures = criticalFailures
        self.coldSeconds = coldSeconds; self.medianSeconds = medianSeconds; self.worstSeconds = worstSeconds
        self.initialLoadSeconds = initialLoadSeconds ?? coldSeconds
    }
    public var wordErrorRate: Double { Double(wordErrors) / Double(max(1, referenceWords)) }
    public var admissible: Bool {
        completed == AdaptiveASRCorpus.clipsPerLanguage && referenceWords > 0 && wordErrors >= 0
            && criticalFailures == 0 && wordErrorRate <= 0.20 && coldSeconds.isFinite && coldSeconds >= 0
            && initialLoadSeconds.isFinite && initialLoadSeconds >= 0
            && medianSeconds.isFinite && medianSeconds > 0 && worstSeconds.isFinite && worstSeconds >= medianSeconds
    }
}
public struct AdaptiveASRProfile: Codable, Equatable, Sendable {
    public let key: AdaptiveASRKey
    public let scores: [AdaptiveASRScore]
    public init(key: AdaptiveASRKey, scores: [AdaptiveASRScore]) { self.key = key; self.scores = scores }
    public var complete: Bool {
        scores.count == AdaptiveASREngine.allCases.count && Set(scores.map(\.engine)) == Set(AdaptiveASREngine.allCases)
            && scores.allSatisfy { $0.completed == AdaptiveASRCorpus.clipsPerLanguage && $0.referenceWords > 0
                && $0.wordErrors >= 0 && $0.criticalFailures >= 0 && $0.coldSeconds.isFinite && $0.coldSeconds >= 0
                && $0.initialLoadSeconds.isFinite && $0.initialLoadSeconds >= 0
                && $0.medianSeconds.isFinite && $0.medianSeconds > 0 && $0.worstSeconds.isFinite && $0.worstSeconds >= $0.medianSeconds }
    }
}
public enum AdaptiveASRPolicy {
    public static let revision = 3
    /// Exact Mac F16/Tiny East matched cohorts: the 24 December public
    /// corpus and 25 December independent held-out eight per language.
    /// Take the conservative per-model floor, never pool overlapping clips
    /// or transfer Q8/old engine scores. The broader RU sample revealed a
    /// quality gap hidden by the four-clip local tie.
    /// iOS Q8 remains diagnostic-only pending complete product qualification.
    public static func macPrior(_ language: SpeechLanguage) -> [AdaptiveASREngine: Double]? {
        guard ModelDescriptor.turbo.sha256 == "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69",
              TinyASRPack.east.sha256 == "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53" else { return nil }
        switch language {
        case .english: return [.tinyEast: max(9.0 / 88, 9.0 / 176), .whisper: max(6.0 / 88, 7.0 / 176)]
        case .russian: return [.tinyEast: 12.0 / 187, .whisper: 8.0 / 187]
        default: return nil
        }
    }
    /// No local timing profile: use only a complete qualified quality prior.
    /// Ties, missing, invalid or poor-quality evidence preserve existing routing.
    public static func preferredQualifiedPrior(_ prior: [AdaptiveASREngine: Double]) -> AdaptiveASREngine? {
        guard prior.count == AdaptiveASREngine.allCases.count,
              AdaptiveASREngine.allCases.allSatisfy({ engine in
                  guard let rate = prior[engine] else { return false }
                  return rate.isFinite && rate >= 0 && rate <= 0.20
              }) else { return nil }
        let sorted = prior.sorted { $0.value < $1.value }
        guard sorted.count >= 2, sorted[0].value < sorted[1].value else { return nil }
        return sorted[0].key
    }
    private static func quality(_ s: AdaptiveASRScore, prior: [AdaptiveASREngine: Double]) -> Double {
        max(s.wordErrorRate, prior[s.engine] ?? 0)
    }
    private static func cost(_ s: AdaptiveASRScore) -> Double { s.medianSeconds + s.coldSeconds / 4 }
    /// Mirror Android 19f92c5d: quality wins with modest delays; a faster, safe
    /// near-quality route may win only for a material slowdown in real seconds.
    public static func winner(_ profile: AdaptiveASRProfile, prior: [AdaptiveASREngine: Double] = [:]) -> AdaptiveASREngine? {
        guard profile.complete else { return nil }
        let eligible = profile.scores.filter { score in
            guard score.admissible else { return false }
            if let floor = prior[score.engine] {
                guard floor.isFinite, floor >= 0, floor <= 0.20 else { return false }
            }
            return true
        }
        guard let best = eligible.sorted(by: {
            let lhs = quality($0, prior: prior), rhs = quality($1, prior: prior)
            return lhs == rhs ? cost($0) < cost($1) : lhs < rhs
        }).first else { return nil }
        guard let faster = eligible.first(where: { $0.engine != best.engine && cost($0) < cost(best) }) else { return best.engine }
        let warm = best.medianSeconds, otherWarm = faster.medianSeconds
        let first = warm + best.coldSeconds, otherFirst = otherWarm + faster.coldSeconds
        func materiallySlower(_ a: Double, _ b: Double, _ delta: Double) -> Bool { a >= 2 * b && a - b >= delta }
        let material = materiallySlower(warm, otherWarm, 0.15) || materiallySlower(first, otherFirst, 0.5)
        let extreme = materiallySlower(warm, otherWarm, 1) || materiallySlower(first, otherFirst, 3)
        let reverse = materiallySlower(otherWarm, warm, 0.15) || materiallySlower(otherFirst, first, 0.5)
        let loss = quality(faster, prior: prior) - quality(best, prior: prior)
        return material && !reverse && loss <= (extreme ? 0.05 : 0.02) ? faster.engine : best.engine
    }
    /// Explicit source and complete short local audio only. Not a qualification
    /// for the microphone preview, automatic detection, two-way or long files.
    public static func qualifiesForShortAudio(language: SpeechLanguage?, duration: Double,
                                              fixedSingleDirection: Bool, local: Bool, hasPreview: Bool) -> Bool {
        (language == .english || language == .russian) && duration.isFinite && duration > 0 && duration <= 30
            && fixedSingleDirection && local && !hasPreview
    }
    public static func tokens(_ text: String) -> [String] {
        let normalized = text.precomposedStringWithCompatibilityMapping.lowercased().replacingOccurrences(of: "ё", with: "е")
        return normalized.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }
    public static func editDistance(_ expected: [String], _ observed: [String]) -> Int {
        var row = Array(0...observed.count)
        for (i, a) in expected.enumerated() {
            var next = [i + 1] + Array(repeating: 0, count: observed.count)
            for (j, b) in observed.enumerated() {
                next[j + 1] = min(row[j + 1] + 1, next[j] + 1, row[j] + (a == b ? 0 : 1))
            }
            row = next
        }
        return row[observed.count]
    }
    /// Conservative guard for visibly unusable output. This is not a general
    /// semantic detector, nor does it alter or silently repair a transcript.
    public static func usable(_ text: String, language: SpeechLanguage) -> Bool {
        guard text.utf8.count <= 16_384, !text.lowercased().contains("<unk>"),
              !tokens(text).isEmpty else { return false }
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return false }
        if language == .russian || language.rawValue == "uk" {
            let count = letters.filter { (0x0400...0x052F).contains($0.value) }.count
            return count * 2 >= letters.count
        }
        if language == .english {
            let count = letters.filter { (0x0041...0x005A).contains($0.value) || (0x0061...0x007A).contains($0.value) || (0x00C0...0x024F).contains($0.value) }.count
            return count * 2 >= letters.count
        }
        return false
    }
    public static func criticalPreserved(_ tokens: [String], in output: [String]) -> Bool {
        var counts: [String: Int] = [:]
        for word in output { counts[word, default: 0] += 1 }
        for word in tokens {
            guard counts[word, default: 0] > 0 else { return false }
            counts[word, default: 0] -= 1
        }
        return true
    }
}
public enum AdaptiveASRError: Error { case corpus, incomplete, budget, identity }

public struct AdaptiveASRClip: Sendable {
    public let id: String
    public let reference: String
    public let criticalTokens: [String]
    public let audio: CapturedAudio
}
public enum AdaptiveASRCorpus {
    public static let digest = "15835879f15c807ceba295491878c99d8263ac5e13e37ae2a37ef16c9d0bdcef"
    public static let clipsPerLanguage = 4
    private struct Manifest: Decodable {
        let schema: Int
        let fixtures: [Row]
    }
    private struct Row: Decodable {
        let id: String, language: String, gold: String, pcmsha256: String
        let frames: Int
        let criticalTokens: [String]
    }
    private static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    public static func clips(for language: SpeechLanguage) throws -> [AdaptiveASRClip] {
        guard let url = Bundle.module.url(forResource: "AdaptiveASRManifest", withExtension: "json") else { throw AdaptiveASRError.corpus }
        let data = try Data(contentsOf: url)
        guard hash(data) == digest else { throw AdaptiveASRError.corpus }
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        let rows = manifest.fixtures.filter { $0.language == language.rawValue }
        guard manifest.schema == 1, rows.count == clipsPerLanguage, Set(rows.map(\.id)).count == clipsPerLanguage else { throw AdaptiveASRError.corpus }
        return try rows.map { row in
            guard row.frames > 0, row.frames <= 30 * 16000, row.id.hasPrefix("pk-" + row.language + "-fleurs-"),
                  let url = Bundle.module.url(forResource: row.id, withExtension: "pcm") else { throw AdaptiveASRError.corpus }
            let bytes = try Data(contentsOf: url)
            guard bytes.count == row.frames * 2, hash(bytes) == row.pcmsha256 else { throw AdaptiveASRError.corpus }
            var samples: [Float] = []; samples.reserveCapacity(row.frames)
            bytes.withUnsafeBytes { raw in
                for offset in stride(from: 0, to: raw.count, by: 2) {
                    let word = UInt16(raw[offset]) | (UInt16(raw[offset + 1]) << 8)
                    samples.append(Float(Int16(bitPattern: word)) / 32768)
                }
            }
            return AdaptiveASRClip(id: row.id, reference: row.gold, criticalTokens: row.criticalTokens.flatMap(AdaptiveASRPolicy.tokens), audio: CapturedAudio(samples: samples))
        }
    }
}
/// Sequential real production backends, no recording, history, network or model
/// installation. Native load may not be force-interruptible; cancel/discard and
/// unload before returning. Never persist an incomplete or deadline-exceeded run.
@MainActor public enum AdaptiveASRCalibration {
    public static func run(key: AdaptiveASRKey, installed: [AdaptiveASREngine: URL], backend: any ASRBackend,
                           budgetSeconds: Double = 45,
                           shouldContinue: @escaping @MainActor () -> Bool) async throws -> AdaptiveASRProfile {
        guard Set(installed.keys) == Set(AdaptiveASREngine.allCases), budgetSeconds > 0,
              installed.allSatisfy({ $0.key.matches($0.value) }) else { throw AdaptiveASRError.identity }
        let clips = try AdaptiveASRCorpus.clips(for: key.language)
        let deadline = ProcessInfo.processInfo.systemUptime + budgetSeconds
        func check() throws {
            try Task.checkCancellation()
            guard shouldContinue() else { throw CancellationError() }
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw AdaptiveASRError.budget }
        }
        return try await withTaskCancellationHandler {
            var scores: [AdaptiveASRScore] = []
            do {
                for engine in AdaptiveASREngine.allCases {
                    try check()
                    let start = ProcessInfo.processInfo.systemUptime
                    try await backend.load(modelURL: installed[engine]!)
                    let initial = ProcessInfo.processInfo.systemUptime - start
                    try check()
                    var errors = 0, words = 0, critical = 0
                    var times: [Double] = []
                    for clip in clips {
                        try check()
                        let started = ProcessInfo.processInfo.systemUptime
                        let result = try await backend.transcribe(clip.audio, language: key.language)
                        let elapsed = ProcessInfo.processInfo.systemUptime - started
                        try check()
                        guard result.engineID == engine.modelID, result.language == key.language else { throw AdaptiveASRError.identity }
                        let reference = AdaptiveASRPolicy.tokens(clip.reference)
                        let valid = AdaptiveASRPolicy.usable(result.text, language: key.language)
                        let observed = valid ? AdaptiveASRPolicy.tokens(result.text) : []
                        if !valid || !AdaptiveASRPolicy.criticalPreserved(clip.criticalTokens, in: observed) { critical += 1 }
                        errors += AdaptiveASRPolicy.editDistance(reference, observed); words += reference.count
                        times.append(elapsed)
                    }
                    await backend.unload()
                    try check()
                    let repeated = ProcessInfo.processInfo.systemUptime
                    try await backend.load(modelURL: installed[engine]!)
                    let cold = ProcessInfo.processInfo.systemUptime - repeated
                    await backend.unload()
                    try check()
                    let ordered = times.sorted()
                    guard ordered.count == AdaptiveASRCorpus.clipsPerLanguage else { throw AdaptiveASRError.incomplete }
                    scores.append(AdaptiveASRScore(engine: engine, referenceWords: words, wordErrors: errors,
                                                   completed: ordered.count, criticalFailures: critical, coldSeconds: cold,
                                                   medianSeconds: (ordered[1] + ordered[2]) / 2, worstSeconds: ordered[3], initialLoadSeconds: initial))
                }
                let profile = AdaptiveASRProfile(key: key, scores: scores)
                guard profile.complete else { throw AdaptiveASRError.incomplete }
                return profile
            } catch {
                await backend.unload()
                throw error
            }
        } onCancel: { backend.cancel() }
    }
}
