import CryptoKit
import Foundation

/// One optional offline import. The two monolingual targets do not take a language marker.
public enum OpusTiny {
    public static let filename = "Kat-OPUS-Tiny-RU-EN.tar.bz2"
    public static let maxTokens = 255
    public static func route(_ source: SpeechLanguage, _ target: SpeechLanguage) -> OpusDirectionRoute? {
        guard source != target, TranslationModel.opusTiny.supports(source: source, target: target) else { return nil }
        return OpusDirectionRoute(packageID: TranslationModel.opusTiny.rawValue,
            direction: source.rawValue + "-" + target.rawValue,
            sources: [source.rawValue], targets: [target.rawValue], markers: [:], parts: [])
    }

    private struct Archive: Decodable {
        let byteCount: Int64
        let sha256: String
    }
    private static let pinned: (ModelPackage, Archive)? = {
        guard let url = Bundle.module.url(forResource: "opus-tiny", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let package = try? JSONDecoder().decode(ModelPackage.self, from: data),
              let archive = try? JSONDecoder().decode(Archive.self, from: data),
              package.id == TranslationModel.opusTiny.rawValue, package.archiveRoot == package.id,
              package.files.count == 12 else { return nil }
        return (package, archive)
    }()
    public static var archiveDigest: String { pinned?.1.sha256 ?? "" }
    public static var archiveBytes: Int64 { pinned?.1.byteCount ?? 0 }
    public static var installedBytes: Int64 { pinned?.0.expandedBytes ?? 0 }

    public static func installed(in store: PackageStore) async throws -> URL? {
        guard let (package, _) = pinned else { throw PackageError.incomplete }
        return try await store.readyDirectory(for: package)
    }

    public static func install(_ file: URL, in store: PackageStore) async throws -> URL {
        guard let (package, archive) = pinned, file.isFileURL else { throw PackageError.incomplete }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let attrs = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true,
              attrs.fileSize.map(Int64.init) == archive.byteCount else { throw PackageError.integrity }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        var bytes = 0
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            bytes += chunk.count
            guard bytes <= archive.byteCount else { throw PackageError.integrity }
            hash.update(data: chunk)
        }
        guard bytes == archive.byteCount,
              hash.finalize().map({ String(format: "%02x", $0) }).joined() == archive.sha256
        else { throw PackageError.integrity }
        return try await store.install(archive: file, package: package)
    }

    public static func remove(from store: PackageStore) async throws {
        guard let (package, _) = pinned else { throw PackageError.incomplete }
        try await store.remove(package)
    }
}
