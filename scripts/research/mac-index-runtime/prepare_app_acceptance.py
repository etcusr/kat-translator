#!/usr/bin/env python3
"""Prepare an isolated, disposable hosted-XCTest app; never build or install it.

Run on the Mac used for acceptance, after promoting the frozen modern runtime.
Only tracked working-tree source and explicitly included new files are copied.
The fixture-only adaptations are the data root, target identity/signing and a host
startup guard before AppModel can clean temporary exports.
Dependencies are read-only build inputs; do not run dependency preparation from
the snapshot. The receipt also contains the exact, still-unexecuted test commands.
"""
import argparse
import hashlib
import json
import os
import plistlib
from pathlib import Path
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

REPO = Path(__file__).resolve().parents[3]
SOURCE_ROOTS = ("apps", "shared", "assets", "scripts", "tests")
ROOT_FILE = "shared/apple/Models/ModelDownloader.swift"
ENTRY_FILE = "apps/macos/KatMacApp.swift"
GENERATOR = "scripts/generate-macos-project.py"
PROJECT = "apps/macos/KatTranslatorMac.xcodeproj"
TESTS = (
    "MacRuntimeTests/MacMLXIntegrationTests/testGlossaryDefaultOffAndSavedChoice",
    "MacRuntimeTests/MacMLXIntegrationTests/testChunksDefaultOnAndPreserveExplicitChoice",
    "MacRuntimeTests/MacMLXIntegrationTests/testPackagedRuntimeCancellationLimitsAndRouting",
    "MacRuntimeTests/MacMLXIntegrationTests/testIsolatedAppModelTranslationLifecycle",
    "MacRuntimeTests/MacIntegrationTests/testHostedTestsDisableAutomaticModelLoad",
    "MacRuntimeTests/MacIntegrationTests/testMainTextRequestLeavesImageAndCancellationReleasesControls",
)


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def sha(path):
    result = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def relative_file(value):
    path = Path(value)
    require(not path.is_absolute() and ".." not in path.parts, "Expected a repository-relative file")
    require(path.parts and path.parts[0] in SOURCE_ROOTS, "File is outside source roots")
    return path.as_posix()


def source_files(repo, includes):
    raw = subprocess.check_output(
        ["git", "-C", str(repo), "ls-files", "-z", "--", *SOURCE_ROOTS])
    tracked = {x.decode() for x in raw.split(b"\0") if x}
    selected = tracked | {relative_file(x) for x in includes}
    # Xcode projects are generated below, not copied and silently rewritten.
    excluded = sorted(x for x in selected if any(p.endswith(".xcodeproj") for p in Path(x).parts))
    selected.difference_update(excluded)
    files = []
    missing = []
    for name in sorted(selected):
        path = repo / name
        if not path.exists() and name in tracked:
            missing.append(name)  # Preserve a working-tree deletion.
            continue
        require(path.is_file() and not path.is_symlink(), "Expected a regular source file: " + name)
        files.append(name)
    return files, excluded, missing


def replace_once(path, old, new):
    text = path.read_text()
    require(text.count(old) == 1, "Source adaptation anchor changed: " + str(path.name))
    path.write_text(text.replace(old, new))


def model_catalog(repo, model):
    model = model.resolve()
    research = (repo / "model-store/research").resolve()
    require(research in model.parents, "Use an explicit research model, never the personal model store")
    catalog = json.loads((repo / "assets/catalogs/index-mlx-package.json").read_text())
    expected = {x["path"]: x for x in catalog}
    require(set(p.name for p in model.iterdir()) == set(expected), "Model directory must contain exactly the pinned package files")
    for name, item in expected.items():
        path = model / name
        require(path.is_file() and not path.is_symlink(), "Model files must be regular files")
        require(path.stat().st_size == item["byteCount"] and sha(path) == item["sha256"],
                "Pinned model verification failed: " + name)
    return {name: {"bytes": row["byteCount"], "sha256": row["sha256"]} for name, row in expected.items()}


def seed_catalog(data, fixture, catalog):
    """Populate only the owned fixture catalog; normal PackageStore verifies it."""
    target = data / "TranslationPackages/index-translate-9b-mlx-mtp2"
    require(not target.exists() and not target.is_symlink(), "Refusing to overwrite fixture catalog")
    target.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["/bin/cp", "-cR", str(fixture), str(target)], check=True)
    verified = {}
    for item in catalog:
        path = target / item["path"]
        require(path.stat().st_size == item["byteCount"] and sha(path) == item["sha256"],
                "Catalog clone integrity failed: " + item["path"])
        verified[item["path"]] = item["sha256"]
    package = {"id": target.name, "archiveRoot": target.name,
               "files": [{key: item[key] for key in ("path", "byteCount", "sha256")} for item in catalog]}
    package_receipt = target / "receipt.json"
    package_receipt.write_text(json.dumps(package, sort_keys=True) + "\n")
    require(not (target.parent / (target.name + ".verified.json")).exists(), "Never fabricate a verification cache")
    return {"status": "seeded_verified_public_fixture", "source": str(fixture), "destination": str(target),
            "model_sha256": verified, "package_receipt_sha256": sha(package_receipt),
            "verification_cache_seeded": False, "source_files_modified_by_seed": False}


def runtime_files(repo, version):
    runtime = repo / "Dependencies/build/index-mlx/IndexPython"
    files = {}
    for package in ("mlx", "mlx_metal"):
        candidates = list(runtime.glob(package + "-*.dist-info/METADATA"))
        require(len(candidates) == 1, "Ambiguous or missing packaged distribution: " + package)
        metadata = candidates[0]
        require("\nVersion: " + version + "\n" in "\n" + metadata.read_text(),
                "Promote the expected modern runtime before preparing acceptance: " + package)
        files["IndexPython/" + metadata.relative_to(runtime).as_posix()] = metadata
    for path in sorted(runtime.rglob("*.metallib")):
        files["IndexPython/" + path.relative_to(runtime).as_posix()] = path
    require(len([x for x in files if x.endswith(".metallib")]) >= 4, "Missing MLX/custom kernel metallibs")
    for name in ("index_mlx.py", "index_glossary.py"):
        files["IndexPython/" + name] = repo / "shared/native/IndexMLX" / name
    # These files are byte-identical after packaging. Mach-O binaries are relocated
    # and signed during bundling; their raw input hashes remain in the receipt.
    frozen = {name: sha(path) for name, path in files.items()}
    native = {p.relative_to(repo).as_posix(): sha(p)
              for p in sorted(runtime.rglob("*"))
              if p.is_file() and p.suffix in (".so", ".dylib")}
    require(native, "Missing frozen native MLX extensions")
    return frozen, native


def configure_scheme(path, environment):
    tree = ET.parse(path)
    action = tree.getroot().find("TestAction")
    require(action is not None, "Generated scheme has no TestAction")
    action.set("shouldUseLaunchSchemeArgsEnv", "NO")
    action.set("parallelizeBuildables", "NO")
    for old in list(action.findall("EnvironmentVariables")) + list(action.findall("CommandLineArguments")):
        action.remove(old)
    values = ET.SubElement(action, "EnvironmentVariables")
    for key, value in sorted(environment.items()):
        ET.SubElement(values, "EnvironmentVariable", key=key, value=str(value), isEnabled="YES")
    arguments = ET.SubElement(action, "CommandLineArguments")
    defaults = {
        "automaticModelLoad": "NO", "automaticSpeechText": "NO",
        "historyRecordText": "NO", "historyRecordAudio": "NO",
        "languageSetupCompleted": "YES", "appInterfaceLanguage": "en",
        "selectedTranslationModel": "index-translate-9b-q4km",
    }
    # Do not override chunk/glossary options here: NSArgumentDomain also wins
    # over UserDefaults(suiteName:), invalidating the saved-preference tests.
    for key, value in defaults.items():
        ET.SubElement(arguments, "CommandLineArgument", argument="-" + key, isEnabled="YES")
        ET.SubElement(arguments, "CommandLineArgument", argument=value, isEnabled="YES")
    tree.write(path, encoding="utf-8", xml_declaration=True)


def prepare(args):
    repo = REPO
    work = args.work.expanduser().resolve()
    host = args.host_root.expanduser().resolve()
    model = args.model.expanduser().resolve()
    owned_parent = (Path.home() / "Library/Developer/Xcode/DerivedData").resolve()
    require((repo / ".build").resolve() in work.parents, "Evidence must be in a new owned repository .build directory")
    require(host.parent == owned_parent and host.name.startswith("KatMLXAcceptance-"),
            "Host root must be a new KatMLXAcceptance-* directory under Xcode DerivedData")
    require(not args.work.expanduser().is_symlink() and not args.host_root.expanduser().is_symlink() and
            not work.exists() and not host.exists(),
            "Refusing to reuse or overwrite an acceptance directory")
    require(re.fullmatch(r"app\.kattranslator\.mlxacceptance\.[A-Za-z0-9.-]+", args.bundle_id),
            "Use a unique disposable app.kattranslator.mlxacceptance.* bundle ID")
    require("Downloads" not in host.parts, "The test host must be outside Downloads")
    container = Path.home() / "Library/Containers" / args.bundle_id
    require(not container.exists() and not container.is_symlink(), "Use a fresh unique sandbox container")
    expected_runtime, native_inputs = runtime_files(repo, args.expected_mlx_version)
    expected_model = model_catalog(repo, model)
    includes = args.include + [Path(__file__).relative_to(repo).as_posix()]
    names, excluded, deleted = source_files(repo, includes)
    before = {name: sha(repo / name) for name in names}
    work.mkdir(parents=True)
    host.mkdir(parents=True)
    source = host / "source"
    source.mkdir()
    data, fixture = host / "test-data", host / "model"
    tmp = container / "Data/tmp"  # macOS creates this private container at app launch.
    data.mkdir()
    for name in names:
        target = source / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(repo / name, target)
        require(sha(target) == before[name], "Source changed while copying: " + name)
    (source / "Dependencies").symlink_to(repo / "Dependencies")
    (source / ".build").mkdir()
    wayu = repo / ".build/wayu-env"
    require((wayu / "lib/python3.11/site-packages/onnxruntime/capi/libonnxruntime.1.30.0.dylib").is_file(),
            "Missing existing Wayu runtime build input")
    (source / ".build/wayu-env").symlink_to(wayu)
    # APFS copy-on-write clone of public, verified research weights.
    subprocess.run(["/bin/cp", "-cR", str(model), str(fixture)], check=True)
    for name, row in expected_model.items():
        require(sha(fixture / name) == row["sha256"], "Cloned model hash mismatch: " + name)
    # Existing integration controls require packages.ready even with a prepared
    # mock pipeline. Seed public model files, not a shortcut around verification.
    catalog_seed = seed_catalog(data, fixture,
                                json.loads((source / "assets/catalogs/index-mlx-package.json").read_text()))
    catalog_seed_path = work / "catalog-seed.json"
    catalog_seed_path.write_text(json.dumps(catalog_seed, indent=2, sort_keys=True) + "\n")
    old_root = ('    nonisolated static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]\n'
                '        .appendingPathComponent("OfflineTranslator", isDirectory: true)')
    new_root = "    nonisolated static let root = URL(fileURLWithPath: " + json.dumps(str(data), ensure_ascii=False) + ", isDirectory: true)"
    replace_once(source / ROOT_FILE, old_root, new_root)
    # Foundation ignores TMPDIR on this macOS. The signing sandbox supplies a
    # private container temp; refuse to start before AppModel if that differs.
    entry_anchor = "    init() {\n        // The embedded Index runtime"
    startup = ("    init() {\n"
               "        // Disposable acceptance host: fail before AppModel creates or cleans data.\n"
               "        guard Bundle.main.bundleIdentifier == " + json.dumps(args.bundle_id) + " else {\n"
               '            fatalError("Acceptance host bundle ID mismatch")\n        }\n'
               "        let acceptanceData = URL(fileURLWithPath: " + json.dumps(str(data), ensure_ascii=False) + ").resolvingSymlinksInPath()\n"
               "        guard ModelDownloader.root.resolvingSymlinksInPath().path == acceptanceData.path else {\n"
               '            fatalError("Acceptance host data root mismatch")\n        }\n'
               "        let acceptanceTemporary = URL(fileURLWithPath: " + json.dumps(str(tmp), ensure_ascii=False) + ").resolvingSymlinksInPath()\n"
               "        guard FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path == acceptanceTemporary.path else {\n"
               '            fatalError("Acceptance host temporary directory mismatch")\n        }\n'
               "        // The embedded Index runtime")
    replace_once(source / ENTRY_FILE, entry_anchor, startup)
    replace_once(source / GENERATOR, "'PRODUCT_BUNDLE_IDENTIFIER':'org.openoffline.translator.mac',",
                 "'PRODUCT_BUNDLE_IDENTIFIER':" + repr(args.bundle_id) + ",")
    replace_once(source / GENERATOR, "'PRODUCT_BUNDLE_IDENTIFIER':'org.openoffline.translator.mac.'+name,",
                 "'PRODUCT_BUNDLE_IDENTIFIER':" + repr(args.bundle_id + ".") + "+name,")
    # Keep ENABLE_APP_SANDBOX=NO so the unchanged bundle script packages the
    # modern direct Python, not the Store Python. Only this target's explicit
    # signing entitlements enable sandboxing for data isolation during XCTest.
    fixture_entitlements = source / ".build/acceptance-host.entitlements"
    fixture_entitlements.write_bytes(plistlib.dumps({
        "com.apple.security.app-sandbox": True,
        "com.apple.security.temporary-exception.files.absolute-path.read-write": [str(host) + "/"],
    }))
    replace_once(source / GENERATOR, "'$(KAT_REPO_ROOT)/apps/macos/KatMac.entitlements'",
                 "'$(KAT_REPO_ROOT)/.build/acceptance-host.entitlements'")
    # Discard ambient experiment switches. Explicit ad-hoc signing is restricted to
    # this disposable target; the production generator/signing policy is untouched.
    environment = {k: v for k, v in os.environ.items() if not k.startswith(("KAT_", "OT_"))}
    environment.update(DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer", KAT_MAC_SIGNING_IDENTITY="-")
    subprocess.run([sys.executable, str(source / GENERATOR)], cwd=source, env=environment, check=True)
    resource_receipt = host / "resource-freeze.json"
    resource_receipt.write_text(json.dumps({
        "schema": 1, "expected_mlx_version": args.expected_mlx_version,
        "files": expected_runtime, "model_files": expected_model,
    }, indent=2, sort_keys=True) + "\n")
    test_environment = {
        "KAT_APP_ACCEPTANCE": "1", "KAT_MLX_INTEGRATION": "1",
        "KAT_MLX_MODEL_PATH": str(fixture), "KAT_ACCEPTANCE_HOST_ROOT": str(host),
        "KAT_ACCEPTANCE_DATA_ROOT": str(data), "KAT_ACCEPTANCE_BUNDLE_ID": args.bundle_id,
        "KAT_ACCEPTANCE_RESOURCE_RECEIPT": str(resource_receipt),
        "KAT_ACCEPTANCE_RESOURCE_SHA256": sha(resource_receipt),
        "KAT_EXPECTED_MLX_VERSION": args.expected_mlx_version,
        "KAT_ACCEPTANCE_TEMP_ROOT": str(tmp), "TMPDIR": str(tmp) + "/",
    }
    scheme = source / PROJECT / "xcshareddata/xcschemes/KatTranslatorMac.xcscheme"
    configure_scheme(scheme, test_environment)
    source_after = {name: sha(source / name) for name in names}
    differences = sorted(name for name in names if source_after[name] != before[name])
    require(differences == sorted([ROOT_FILE, GENERATOR, ENTRY_FILE]), "Unexpected snapshot source adaptation")
    require(all(sha(repo / name) == digest for name, digest in before.items()), "Original sources changed during preparation")
    # Generated project/scheme are outputs and have separate hashes, not source adaptations.
    generated = {p.relative_to(source).as_posix(): sha(p)
                 for p in (source / PROJECT).rglob("*") if p.is_file()}
    generated[fixture_entitlements.relative_to(source).as_posix()] = sha(fixture_entitlements)
    common = ["xcodebuild", "-project", str(source / PROJECT), "-scheme", "KatTranslatorMac",
              "-configuration", "Release", "-destination", "platform=macOS,arch=arm64",
              "-derivedDataPath", str(host / "DerivedData"), "-parallel-testing-enabled", "NO",
              "-jobs", "4", "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES"]
    selectors = ["-only-testing:" + name for name in TESTS]
    receipt = {
        "schema": 1, "status": "prepared_not_built", "repo": str(repo), "host_root": str(host),
        "bundle_id": args.bundle_id, "expected_mlx_version": args.expected_mlx_version,
        "source_root": str(source), "original_sha256": before, "snapshot_sha256": source_after,
        "source_adaptations": differences, "excluded_generated_projects": excluded,
        "identity_scope": "Normal build-identity.py fingerprints the disposable snapshot, including its explicit fixture adaptations; no Git dependency or production identity-policy change",
        "deleted_tracked_files": deleted, "generated_sha256": generated,
        "read_only_input_links": ["Dependencies", ".build/wayu-env"],
        "isolation": {"method": "disposable signing sandbox", "container": str(container),
                      "temporary_root": str(tmp), "build_setting_ENABLE_APP_SANDBOX": "NO",
                      "signing_entitlement_app_sandbox": True,
                      "XCTest_base_entitlements": "standard Xcode injection; actual XML saved at verification",
                      "file_exceptions_read_write": [str(host) + "/"],
                      "runtime_profile": "modern direct; not Store acceptance"},
        "native_input_sha256": native_inputs, "model_source": str(model),
        "runtime_lock_sha256": sha(repo / "Dependencies/index-mlx.lock.json"),
        "resource_receipt": str(resource_receipt), "resource_receipt_sha256": sha(resource_receipt),
        "catalog_seed": str(catalog_seed_path), "catalog_seed_sha256": sha(catalog_seed_path),
        "test_environment": test_environment, "tests": list(TESTS),
        "commands": {
            "build": common + ["build-for-testing"] + selectors,
            "test": common + ["test-without-building", "-resultBundlePath", str(host / "Acceptance.xcresult")] + selectors,
        },
        "command_environment": {"DEVELOPER_DIR": environment["DEVELOPER_DIR"], "KAT_MAC_SIGNING_IDENTITY": "-"},
        "limitations": ["Sandboxed disposable host, not production entitlements or Store acceptance",
                        "No GUI click acceptance", "No installer/catalog model-load test",
                        "No ASR or speech synthesis", "No iOS MLX applicability claim"],
    }
    receipt_path = work / "acceptance.json"
    receipt_path.write_text(json.dumps(receipt, indent=2, sort_keys=True) + "\n")
    (work / "host").symlink_to(host)
    print(receipt_path)


def verify(args):
    receipt = json.loads(args.receipt.read_text())
    require(receipt["schema"] == 1, "Unsupported receipt")
    repo, source = Path(receipt["repo"]), Path(receipt["source_root"])
    for name, digest in receipt["original_sha256"].items():
        require(sha(repo / name) == digest, "Original source changed: " + name)
    for name, digest in {**receipt["snapshot_sha256"], **receipt["generated_sha256"]}.items():
        require(sha(source / name) == digest, "Prepared source changed: " + name)
    for name, digest in receipt["native_input_sha256"].items():
        require(sha(repo / name) == digest, "Native runtime input changed: " + name)
    require(sha(repo / "Dependencies/index-mlx.lock.json") == receipt["runtime_lock_sha256"], "Runtime lock changed")
    freeze_path = Path(receipt["resource_receipt"])
    require(sha(freeze_path) == receipt["resource_receipt_sha256"], "Resource receipt changed")
    freeze = json.loads(freeze_path.read_text())
    model = Path(receipt["test_environment"]["KAT_MLX_MODEL_PATH"])
    for name, row in freeze["model_files"].items():
        require((model / name).stat().st_size == row["bytes"] and sha(model / name) == row["sha256"],
                "Prepared model changed: " + name)
    if "catalog_seed" in receipt:
        seed_path = Path(receipt["catalog_seed"])
        require(sha(seed_path) == receipt["catalog_seed_sha256"], "Catalog seed receipt changed")
        seed = json.loads(seed_path.read_text())
        catalog = Path(receipt["test_environment"]["KAT_ACCEPTANCE_DATA_ROOT"]) / "TranslationPackages/index-translate-9b-mlx-mtp2"
        require(Path(seed["destination"]) == catalog and seed["verification_cache_seeded"] is False,
                "Unexpected seeded catalog")
        require(sha(catalog / "receipt.json") == seed["package_receipt_sha256"], "Catalog package receipt changed")
        for name, row in freeze["model_files"].items():
            require((catalog / name).stat().st_size == row["bytes"] and sha(catalog / name) == row["sha256"],
                    "Seeded catalog model changed: " + name)
    current, _ = runtime_files(repo, receipt["expected_mlx_version"])
    require(current == freeze["files"], "Expected runtime inputs changed")
    if args.app:
        info = plistlib.loads((args.app / "Contents/Info.plist").read_bytes())
        require(info.get("CFBundleIdentifier") == receipt["bundle_id"], "Wrong packaged bundle ID")
        expected_entitlements = plistlib.loads((source / ".build/acceptance-host.entitlements").read_bytes())
        signed = subprocess.run(["codesign", "-d", "--entitlements", ":-", str(args.app)],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
        actual = plistlib.loads(signed.stdout)
        standard_test_keys = {
            "com.apple.security.get-task-allow",
            "com.apple.security.temporary-exception.files.absolute-path.read-only",
            "com.apple.security.temporary-exception.mach-lookup.global-name",
        }
        require(set(actual) <= set(expected_entitlements) | standard_test_keys,
                "Unexpected signed fixture entitlements")
        require(all(actual.get(key) == value for key, value in expected_entitlements.items()),
                "Signed fixture sandbox/write scope differs")
        require(actual.get("com.apple.security.temporary-exception.files.absolute-path.read-only", []) in ([], ["/"]),
                "Unexpected readonly XCTest exception")
        require(set(actual.get("com.apple.security.temporary-exception.mach-lookup.global-name", [])) <= {
            "com.apple.testmanagerd", "com.apple.dt.testmanagerd.runner", "com.apple.coresymbolicationd"},
            "Unexpected testmanager exception")
        signed_receipt = args.receipt.parent / "signed-fixture-entitlements.plist"
        if signed_receipt.exists():
            require(plistlib.loads(signed_receipt.read_bytes()) == actual, "Signed entitlement receipt changed")
        else:
            signed_receipt.write_bytes(signed.stdout)
        for name, digest in freeze["files"].items():
            require(sha(args.app / "Contents/Resources" / name) == digest, "Packaged resource differs: " + name)
    print(json.dumps({"status": "verified", "sources": len(receipt["original_sha256"]),
                      "tests_expected": len(receipt["tests"]), "packaged_resources": bool(args.app)}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    prepare_parser = commands.add_parser("prepare")
    prepare_parser.add_argument("--work", type=Path, required=True)
    prepare_parser.add_argument("--host-root", type=Path, required=True)
    prepare_parser.add_argument("--model", type=Path, required=True)
    prepare_parser.add_argument("--bundle-id", required=True)
    prepare_parser.add_argument("--expected-mlx-version", default="0.32.5")
    prepare_parser.add_argument("--include", action="append", default=[], help="Explicit new source file to include")
    verify_parser = commands.add_parser("verify")
    verify_parser.add_argument("--receipt", type=Path, required=True)
    verify_parser.add_argument("--app", type=Path)
    args = parser.parse_args()
    (prepare if args.command == "prepare" else verify)(args)


if __name__ == "__main__":
    main()
