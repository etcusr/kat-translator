import Foundation

/// OPUS-MT Big direction packages from assets/catalogs/opus-direction-packages.json (shared with
/// Android). Each package holds one model directory; routes map app language ids to it, with
/// the target-language marker multi-target models require. Catalog order is routing priority.
public struct OpusDirectionRoute: Sendable, Equatable {
    public let packageID: String
    public let direction: String
    public let sources: Set<String>
    public let targets: Set<String>
    public let markers: [String: String]
    public let parts: [VoicePackagePart]
    public var bytes: Int64 { parts.reduce(0) { $0 + $1.byteCount } }
    public var hosted: Bool { !parts.contains { $0.remoteURL.absoluteString.contains("HOSTING-PENDING") } }
    public func covers(_ source: String, _ target: String) -> Bool { source != target && sources.contains(source) && targets.contains(target) }
    public func marker(_ target: String) -> String { markers[target] ?? "" }
}

public enum OpusDirectionRoutes {
    private struct Entry: Decodable {
        let id: String; let direction: String; let sources: [String]; let targets: [String]
        let markers: [String: String]; let parts: [VoicePackagePart]
    }
    public static func decode(_ data: Data) throws -> [OpusDirectionRoute] {
        try JSONDecoder().decode([Entry].self, from: data).compactMap { entry in
            let sources = Set(entry.sources).subtracting(["uk"])
            let targets = Set(entry.targets).subtracting(["uk"])
            guard !sources.isEmpty, !targets.isEmpty else { return nil }
            let parts = entry.parts.map { part -> VoicePackagePart in
                // The Android catalog is shared. Only Apple ships these verified mirrors.
                let direction = entry.direction
                guard ["fi-zle", "zle-fi", "en-fi", "fi-en"].contains(direction),
                      entry.id == "opus-tc-big-" + direction + "-int8",
                      part.remoteURL.absoluteString.contains("HOSTING-PENDING"),
                      let file = part.path.split(separator: "/").last,
                      part.path == direction + "/" + file,
                      ["model.bin", "source.spm", "target.spm", "config.json", "shared_vocabulary.json"].contains(String(file)),
                      let url = URL(string: "https://github.com/etcusr/kat-translator/releases/download/opus-fi-ct2-int8-v1/" + direction + "-" + file)
                else { return part }
                return VoicePackagePart(id: part.id, path: part.path, remoteURL: url, byteCount: part.byteCount, sha256: part.sha256)
            }
            return OpusDirectionRoute(packageID: entry.id, direction: entry.direction, sources: sources, targets: targets,
                                      markers: entry.markers.filter { targets.contains($0.key) }, parts: parts)
        }
    }
    /// Empty when the bundle has no catalog (unit tests of other components).
    public static let all: [OpusDirectionRoute] = {
        guard let url = Bundle.main.url(forResource: "opus-direction-packages", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? decode(data)) ?? []
    }()
    public static var languages: Set<String> { Set(all.flatMap { $0.sources.union($0.targets) }) }
    public static func route(_ source: String, _ target: String, in routes: [OpusDirectionRoute] = all, available: (OpusDirectionRoute) -> Bool = { _ in true }) -> OpusDirectionRoute? {
        routes.first { $0.covers(source, target) && available($0) }
    }
}

/// Resolve only installed, usable packages. The first-run plan uses the same compact preference.
public enum AutoTranslation {
    public static let preferenceKey = "translationAuto"
    public static func resolve(source: SpeechLanguage, target: SpeechLanguage, strongDevice: Bool, memory: UInt64 = ProcessInfo.processInfo.physicalMemory,
                               installed: (TranslationModel) -> Bool, directionInstalled: (String, String) -> Bool) -> TranslationModel? {
        guard source.isEnabled, target.isEnabled else { return nil }
        if let top = CompactTranslation.preferred(source: source, target: target, strongDevice: strongDevice,
                                                  memory: memory, available: installed), installed(top) { return top }
        let opusPair = installed(.opusBig) && TranslationModel.opusBig.supports(source: source, target: target)
        let direction = directionInstalled(source.rawValue, target.rawValue)
        let order: [TranslationModel] = strongDevice ? [.index9B, .voxNexus, .opusBig, .opusDirections, .opusTiny] : [.voxNexus, .opusBig, .opusDirections, .index9B, .opusTiny]
        return order.first {
            switch $0 {
            case .opusBig: return opusPair
            case .opusDirections: return direction
            default: return installed($0) && $0.supports(source: source, target: target)
            }
        }
    }
}
