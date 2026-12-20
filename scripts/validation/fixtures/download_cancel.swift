import Foundation
struct State {
 var generation = 5
 var error: String?
 mutating func cancel() { generation += 1; error = nil }
}
final class DownloadTask {
 var taskDescription: String?
 var cancelled = false
 func cancel() { cancelled = true }
}
final class Session {
 var resumed: Data?
 let disposed = DownloadTask()
 func downloadTask(withResumeData data: Data) -> DownloadTask { resumed = data; return disposed }
}
actor Store {
 private(set) var removals = 0
 func remove(_ model: String) throws { removals += 1 }
}
@MainActor final class Downloader {
 var isManaging = false
 var state = State()
 var currentTask: DownloadTask?
 var storedTaskID: Int?
 var verification: Task<Void,Never>?
 var verificationDrained = false
 var packTask: Task<Void,Never>?
 var installedURL: URL?
 var session: Session? = Session()
 var preparationFails = false
 var preparationAttempts = 0
 let store = Store(), model = "fixture"
 let root: URL
 var resumeURL: URL { root.appendingPathComponent("resume.data") }
 init(_ root: URL) { self.root = root }
 func preparedSession() throws -> Session {
  preparationAttempts += 1
  if preparationFails {
   throw NSError(domain: "CacheFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "cache unavailable"])
  }
  if let session { return session }
  let fresh = Session(); session = fresh; return fresh
 }
 func stagingURL(generation: Int) -> URL { root.appendingPathComponent("staging-\(generation)") }
 func persist() {}
 // PRODUCTION_CANCEL
}
@main struct Probe {
 @MainActor static func main() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let item = Downloader(root), resume = Data("opaque system resume data".utf8)
  item.preparationFails = true // An existing session must not require another cache preflight.
  try resume.write(to: item.resumeURL)
  await item.cancel()
  precondition(item.session?.resumed == resume)
  precondition(item.session?.disposed.cancelled == true)
  precondition(item.session?.disposed.taskDescription == "5")
  precondition(item.preparationAttempts == 0)
  precondition(!FileManager.default.fileExists(atPath: item.resumeURL.path))
  precondition(item.state.generation == 6)
  let emptyRemovals = await item.store.removals
  precondition(emptyRemovals == 1)
  print("PASS: cancel disposes paused transfer")

  let checking = Downloader(root)
  checking.session = nil; checking.preparationFails = true
  try resume.write(to: checking.resumeURL)
  try Data("staged".utf8).write(to: checking.stagingURL(generation: 5))
  checking.verification = Task {
   precondition(Task.isCancelled, "Cancellation must reach pending verification")
   precondition(checking.state.generation == 6, "Old verification must already be invalidated")
   await Task.yield()
   checking.verificationDrained = true
  }
  await checking.cancel()
  precondition(checking.verificationDrained && checking.verification == nil)
  precondition(!checking.isManaging && checking.state.generation == 6)
  precondition(checking.state.error == "cache unavailable")
  let preserved = try Data(contentsOf: checking.resumeURL)
  precondition(preserved == resume)
  precondition(!FileManager.default.fileExists(atPath: checking.stagingURL(generation: 5).path))
  let removals = await checking.store.removals
  precondition(removals == 1)
  print("PASS: cache failure still cancels and drains verification")
  checking.preparationFails = false
  await checking.cancel()
  precondition(checking.session?.resumed == resume && checking.session?.disposed.cancelled == true)
  precondition(checking.session?.disposed.taskDescription == "6")
  precondition(!FileManager.default.fileExists(atPath: checking.resumeURL.path))
  print("PASS: preserved receipt can be disposed on retry")

  let active = Downloader(root), task = DownloadTask()
  active.session = nil; active.preparationFails = true; active.currentTask = task
  active.installedURL = root.appendingPathComponent("already-installed")
  await active.cancel()
  let installedRemovals = await active.store.removals
  precondition(task.cancelled && active.currentTask == nil)
  precondition(active.preparationAttempts == 0 && installedRemovals == 0)
  print("PASS: active cancellation preserves installed model")
  let installed = Downloader(root)
  installed.installedURL = root.appendingPathComponent("VoxNexus.gguf")
  installed.packTask = Task { precondition(Task.isCancelled) }
  await installed.cancel()
  let packRemovals = await installed.store.removals
  precondition(installed.packTask == nil && packRemovals == 0)
  print("PASS: cancel keeps installed assets")
 }
}
