import CryptoKit
private enum MLXAcceptanceFailure: Error {
    case invalid(String)
}

private func mlxAcceptanceRequire(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else { throw MLXAcceptanceFailure.invalid(message) }
}

private struct MLXAcceptanceReceipt: Decodable {
    struct ModelFile: Decodable { let bytes: Int64; let sha256: String }
    let schema: Int
    let expected_mlx_version: String
    let files: [String: String]
    let model_files: [String: ModelFile]
}

private func mlxAcceptanceSHA(_ url: URL) throws -> String {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var digest = SHA256()
    while let data = try file.read(upToCount: 1024 * 1024), !data.isEmpty { digest.update(data: data) }
    return digest.finalize().map { String(format: "%02x", $0) }.joined()
}

/// The host starts AppModel before XCTest. Its data root and actual temporary directory
/// must therefore be isolated by prepare_app_acceptance.py and the disposable
/// signing sandbox, not changed in setUp() or inferred from TMPDIR alone.
private func mlxAcceptanceModel() throws -> URL {
    let env = ProcessInfo.processInfo.environment
    let root = URL(fileURLWithPath: try XCTUnwrap(env["KAT_ACCEPTANCE_HOST_ROOT"])).resolvingSymlinksInPath()
    let data = URL(fileURLWithPath: try XCTUnwrap(env["KAT_ACCEPTANCE_DATA_ROOT"])).resolvingSymlinksInPath()
    let model = URL(fileURLWithPath: try XCTUnwrap(env["KAT_MLX_MODEL_PATH"])).resolvingSymlinksInPath()
    let identifier = try XCTUnwrap(env["KAT_ACCEPTANCE_BUNDLE_ID"])
    try mlxAcceptanceRequire(identifier.hasPrefix("app.kattranslator.mlxacceptance."), "Disposable bundle ID required")
    try mlxAcceptanceRequire(Bundle.main.bundleIdentifier == identifier, "Wrong test host bundle")
    try mlxAcceptanceRequire(root.lastPathComponent.hasPrefix("KatMLXAcceptance-") &&
                             !root.pathComponents.contains("Downloads"), "Owned host outside Downloads required")
    try mlxAcceptanceRequire(data.path == root.appendingPathComponent("test-data").path, "Wrong fixture data root")
    try mlxAcceptanceRequire(ModelDownloader.root.resolvingSymlinksInPath().path == data.path, "Production data root must never be used")
    let temporary = URL(fileURLWithPath: try XCTUnwrap(env["KAT_ACCEPTANCE_TEMP_ROOT"])).resolvingSymlinksInPath()
    let containerData = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath()
    try mlxAcceptanceRequire(Array(containerData.pathComponents.suffix(3)) == ["Containers", identifier, "Data"],
                             "A unique disposable sandbox container is required")
    try mlxAcceptanceRequire(temporary.path == containerData.appendingPathComponent("tmp").path &&
                             FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path == temporary.path,
                             "Temporary exports must stay in the exact private container")
    try mlxAcceptanceRequire(model.path == root.appendingPathComponent("model").path, "Use only cloned research weights")
    let receiptURL = URL(fileURLWithPath: try XCTUnwrap(env["KAT_ACCEPTANCE_RESOURCE_RECEIPT"])).resolvingSymlinksInPath()
    try mlxAcceptanceRequire(receiptURL.path == root.appendingPathComponent("resource-freeze.json").path, "Wrong resource receipt")
    let frozenReceipt = try mlxAcceptanceSHA(receiptURL)
    try mlxAcceptanceRequire(frozenReceipt == env["KAT_ACCEPTANCE_RESOURCE_SHA256"], "Resource receipt changed after preparation")
    let receipt = try JSONDecoder().decode(MLXAcceptanceReceipt.self, from: Data(contentsOf: receiptURL))
    let version = try XCTUnwrap(env["KAT_EXPECTED_MLX_VERSION"])
    try mlxAcceptanceRequire(receipt.schema == 1 && receipt.expected_mlx_version == version, "Unexpected resource version")
    let resources = try XCTUnwrap(Bundle.main.resourceURL)
    for package in ["mlx", "mlx_metal"] {
        let relative = "IndexPython/\(package)-\(version).dist-info/METADATA"
        try mlxAcceptanceRequire(receipt.files[relative] != nil, "Missing distribution in resource receipt")
        let metadata = try String(contentsOf: resources.appendingPathComponent(relative), encoding: .utf8)
        try mlxAcceptanceRequire(("\n" + metadata).contains("\nVersion: \(version)\n"), "Packaged MLX version differs")
    }
    try mlxAcceptanceRequire(receipt.files.count >= 8 && receipt.model_files.count == 8, "Incomplete frozen resources/model")
    for (relative, expected) in receipt.files {
        try mlxAcceptanceRequire(!relative.hasPrefix("/") && !relative.split(separator: "/").contains(".."), "Invalid resource path")
        let digest = try mlxAcceptanceSHA(resources.appendingPathComponent(relative))
        try mlxAcceptanceRequire(digest == expected, "Packaged resource differs: " + relative)
    }
    for (relative, item) in receipt.model_files {
        try mlxAcceptanceRequire(!relative.contains("/") && relative != "..", "Invalid model path")
        let url = model.appendingPathComponent(relative)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        try mlxAcceptanceRequire((attributes[.size] as? NSNumber)?.int64Value == item.bytes, "Model size differs")
        let digest = try mlxAcceptanceSHA(url)
        try mlxAcceptanceRequire(digest == item.sha256, "Model hash differs: " + relative)
    }
    return model
}

