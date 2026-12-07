"""Exercise production cache preparation against isolated real filesystem paths."""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = r'''
import Foundation

enum L10n { static func text(_ value: String) -> String { "localized: " + value } }
final class CacheFileManager: FileManager, @unchecked Sendable {
    let cacheURL: URL
    var requests = 0
    init(_ cacheURL: URL) { self.cacheURL = cacheURL; super.init() }
    override func url(for directory: SearchPathDirectory, in domain: SearchPathDomainMask,
                      appropriateFor url: URL?, create shouldCreate: Bool) throws -> URL {
        precondition(directory == .cachesDirectory && domain == .userDomainMask)
        precondition(url == nil && shouldCreate)
        requests += 1
        return cacheURL
    }
}
enum Downloader {
// PRODUCTION_PREPARATION
}
@main struct Probe {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let cache = root.appendingPathComponent("container/Library/Caches")
        let manager = CacheFileManager(cache)
        precondition(!fm.fileExists(atPath: cache.path))
        try Downloader.prepareDownloadCache(fileManager: manager)
        var directory: ObjCBool = false
        precondition(fm.fileExists(atPath: cache.path, isDirectory: &directory) && directory.boolValue)
        print("PASS: missing cache created")
        let marker = cache.appendingPathComponent("preserved-marker")
        let data = Data("existing cache content".utf8)
        try data.write(to: marker)
        try Downloader.prepareDownloadCache(fileManager: manager)
        let retained = try Data(contentsOf: marker)
        precondition(retained == data)
        print("PASS: existing cache preserved")
        try fm.removeItem(at: cache) // Only this probe's owned temporary fixture.
        try Downloader.prepareDownloadCache(fileManager: manager)
        precondition(fm.fileExists(atPath: cache.path, isDirectory: &directory) && directory.boolValue)
        precondition(manager.requests == 3)
        print("PASS: removed cache recreated")
        let blocked = root.appendingPathComponent("blocked")
        try data.write(to: blocked)
        do {
            try Downloader.prepareDownloadCache(fileManager: CacheFileManager(blocked))
            preconditionFailure("A file cannot serve as the cache directory")
        } catch {
            let wrapped = error as NSError
            precondition(wrapped.domain == "ModelDownload" && wrapped.code == 2)
            guard let cause = wrapped.userInfo[NSUnderlyingErrorKey] as? NSError else {
                preconditionFailure("The filesystem cause must remain available")
            }
            precondition(wrapped.localizedDescription.hasPrefix("localized: "))
            precondition(wrapped.localizedDescription.contains(cause.localizedDescription))
            let unchanged = try Data(contentsOf: blocked)
            precondition(unchanged == data)
        }
        print("PASS: blocked cache exposes localized underlying error")
    }
}
'''


class DownloadCacheTests(unittest.TestCase):
    def test_real_cache_creation_retry_and_failure(self):
        source = (ROOT / 'shared/apple/Models/ModelDownloader.swift').read_text()
        start = source.index('    nonisolated static func prepareDownloadCache(')
        end = source.index('    private func preparedSession()', start)
        fixture = FIXTURE.replace('// PRODUCTION_PREPARATION', source[start:end])
        env = dict(os.environ)
        env.setdefault('DEVELOPER_DIR', '/Applications/Xcode.app/Contents/Developer')
        with tempfile.TemporaryDirectory(prefix='kat-download-cache-') as folder:
            swift, binary = Path(folder) / 'probe.swift', Path(folder) / 'probe'
            swift.write_text(fixture)
            build = subprocess.run(['swiftc', '-module-cache-path', folder + '/modules',
                                    '-parse-as-library', str(swift), '-o', str(binary)],
                                   env=env, text=True, capture_output=True, timeout=90)
            self.assertEqual(build.returncode, 0, build.stderr)
            run = subprocess.run([str(binary)], env=env, text=True, capture_output=True, timeout=15)
            self.assertEqual(run.returncode, 0, run.stderr)
            for outcome in ('missing cache created', 'existing cache preserved',
                            'removed cache recreated', 'blocked cache exposes localized underlying error'):
                self.assertIn('PASS: ' + outcome, run.stdout)
