#!/usr/bin/env python3
"""Test E01 preparation guards with fake runtime bytes; never import ML."""
from pathlib import Path
import hashlib
import json
import os
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SOURCE = Path(os.environ.get("KAT_RESEARCH_GUARD_MODULE",
                            str(ROOT / "scripts/research/mac-index-runtime/prepare_mlx_candidate.py")))


class CandidateGuards(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="kat-e01-guards-")
        self.root = Path(self.temp.name).resolve()
        self.script = self.root / "scripts/research/mac-index-runtime/prepare_mlx_candidate.py"
        self.script.parent.mkdir(parents=True)
        shutil.copy2(SOURCE, self.script)
        self.api = runpy.run_path(str(self.script))
        self.baseline = self.root / ".build/translation-experiments-2026-12-01/baseline/IndexPython"
        self.modern = self.root / "Dependencies/build/index-mlx/IndexPython"
        self.make_runtime(self.baseline, "0.32.2", "v21_system_libcpp_abi1")
        self.make_runtime(self.modern, "0.32.5", "nanobind_system_libcpp_abi1_a1_v22")
        files = self.api["inventory"](self.baseline)
        lock = {"mlx_version": "0.32.5", "runtime_profiles": {"compatible_base": {
            "mlx_version": "0.32.2", "frozen_inventory_sha256": self.api["inventory_digest"](files)}}}
        (self.root / "Dependencies/index-mlx.lock.json").write_text(json.dumps(lock))
        self.output = self.root / ".build/rechecks/candidate"

    def tearDown(self):
        self.temp.cleanup()

    def make_runtime(self, directory, version, marker):
        entries = {
            "mlx/core.cpython-311-darwin.so": marker.encode(),
            "support.py": b"# frozen support\n",
        }
        for package, name, tag in [
                ("mlx", "mlx", "cp311-cp311-macosx_26_0_arm64"),
                ("mlx_metal", "mlx-metal", "py3-none-macosx_26_0_arm64")]:
            prefix = package + "-" + version + ".dist-info/"
            entries[prefix + "METADATA"] = ("Name: " + name + "\nVersion: " + version + "\n").encode()
            entries[prefix + "WHEEL"] = ("Wheel-Version: 1.0\nTag: " + tag + "\n").encode()
        for name in self.api["KERNELS"]:
            entries["omlx/custom_kernels/" + name + "/_ext.cpython-311-darwin.so"] = marker.encode()
        for name, value in entries.items():
            path = directory / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(value)

    def tree(self):
        return {str(p.relative_to(self.root)): hashlib.sha256(p.read_bytes()).hexdigest()
                for p in self.root.rglob("*") if p.is_file()}

    def preflight(self, output=None, baseline=None, phase="prepare"):
        return self.api["candidate_preflight"](self.root, output or self.output, baseline, phase)

    def prepared(self):
        candidate, baseline, identity, files = self.preflight(baseline=self.baseline)
        candidate.mkdir(parents=True)
        shutil.copytree(self.modern, candidate / "IndexPython")
        (candidate / "baseline-files.before.json").write_text(json.dumps(files))
        manifest = {"schema_version": 2, "baseline": str(baseline),
                    "candidate": str(candidate / "IndexPython"), "baseline_identity": identity}
        (candidate / "manifest.json").write_text(json.dumps(manifest))
        return candidate, manifest

    def test_new_candidate_requires_explicit_baseline(self):
        before = self.tree()
        with self.assertRaisesRegex(RuntimeError, "baseline-runtime is required"):
            self.preflight()
        self.assertEqual(self.tree(), before)
        self.assertFalse(self.output.exists())

    def test_current_production_0325_is_rejected_before_any_write(self):
        before = self.tree()
        with self.assertRaisesRegex(RuntimeError, "must use mlx and mlx-metal 0.32.2"):
            self.preflight(baseline=self.modern)
        self.assertEqual(self.tree(), before)
        self.assertFalse(self.output.exists())

    def test_valid_baseline_preflight_is_read_only(self):
        before = self.tree()
        candidate, baseline, identity, files = self.preflight(baseline=self.baseline)
        self.assertEqual(candidate, self.output)
        self.assertEqual(baseline, self.baseline)
        self.assertEqual(identity["mlx_version"], "0.32.2")
        self.assertEqual(identity["mlx_metal_version"], "0.32.2")
        self.assertEqual(identity["inventory_sha256"], self.api["inventory_digest"](files))
        self.assertEqual(self.tree(), before)
        self.assertFalse(self.output.exists())

    def test_duplicate_distribution_is_rejected(self):
        path = self.baseline / "mlx-0.32.5.dist-info"
        path.mkdir()
        (path / "METADATA").write_text("Name: mlx\nVersion: 0.32.5\n")
        with self.assertRaisesRegex(RuntimeError, "exactly one baseline mlx distribution"):
            self.preflight(baseline=self.baseline)

    def test_metal_version_must_also_be_0322(self):
        path = self.baseline / "mlx_metal-0.32.2.dist-info/METADATA"
        path.write_text("Name: mlx-metal\nVersion: 0.32.5\n")
        with self.assertRaisesRegex(RuntimeError, "mlx-metal=0.32.5"):
            self.preflight(baseline=self.baseline)

    def test_same_version_different_wheel_platform_is_rejected(self):
        path = self.baseline / "mlx-0.32.2.dist-info/WHEEL"
        path.write_text("Wheel-Version: 1.0\nTag: cp311-cp311-macosx_15_0_arm64\n")
        with self.assertRaisesRegex(RuntimeError, "wheel platform/tag differs"):
            self.preflight(baseline=self.baseline)

    def test_mixed_baseline_native_abi_is_rejected(self):
        path = self.baseline / "omlx/custom_kernels/decode_fast/_ext.cpython-311-darwin.so"
        path.write_bytes(b"nanobind_system_libcpp_abi1_a1_v22")
        with self.assertRaisesRegex(RuntimeError, "not the frozen 0.32.2 v21 ABI"):
            self.preflight(baseline=self.baseline)

    def test_baseline_drift_is_rejected_by_pinned_inventory(self):
        (self.baseline / "support.py").write_text("# modified\n")
        with self.assertRaisesRegex(RuntimeError, "repository-pinned immutable"):
            self.preflight(baseline=self.baseline)

    def test_production_historical_and_broad_outputs_are_protected(self):
        before = self.tree()
        outputs = [
            self.root / "Dependencies/build/new-runtime",
            self.root / ".build",
            self.root / ".build/translation-experiments-2026-12-01",
            self.root / ".build/translation-experiments-2026-12-01/candidate",
            self.root / ".build/translation-experiments-2026-12-01/candidate/child",
            self.root / ".build/translation-experiments-2026-12-01/baseline",
            self.root / "outside"]
        for output in outputs:
            with self.subTest(output=str(output)), self.assertRaises(RuntimeError):
                self.preflight(output=output, baseline=self.baseline)
        self.assertEqual(self.tree(), before)

    def test_source_and_candidate_overlap_is_rejected(self):
        source = self.root / ".build/independent-source"
        shutil.copytree(self.baseline, source)
        for output in [source, source / "child", source.parent]:
            with self.subTest(output=str(output)), self.assertRaises(RuntimeError):
                self.preflight(output=output, baseline=source)

    def test_existing_candidate_evidence_is_not_overwritten(self):
        self.output.mkdir(parents=True)
        (self.output / "manifest.json").write_text('{"previous":"evidence"}')
        before = self.tree()
        with self.assertRaisesRegex(RuntimeError, "existing evidence is never overwritten"):
            self.preflight(baseline=self.baseline)
        self.assertEqual(self.tree(), before)

    def test_resume_reads_prepared_baseline_without_production_default(self):
        candidate, manifest = self.prepared()
        before = self.tree()
        for phase in ["build", "smoke"]:
            result = self.preflight(output=candidate, phase=phase)
            self.assertEqual(result[1], self.baseline)
            self.assertEqual(result[2], manifest["baseline_identity"])
        self.assertEqual(self.tree(), before)

    def test_resume_rejects_explicit_baseline_override(self):
        candidate, _ = self.prepared()
        other = self.root / ".build/other-baseline"
        shutil.copytree(self.baseline, other)
        with self.assertRaisesRegex(RuntimeError, "does not match the prepared candidate manifest"):
            self.preflight(output=candidate, baseline=other, phase="build")

    def test_resume_rejects_identity_or_before_manifest_drift(self):
        candidate, manifest = self.prepared()
        manifest["baseline_identity"]["mlx_version"] = "0.32.5"
        (candidate / "manifest.json").write_text(json.dumps(manifest))
        with self.assertRaisesRegex(RuntimeError, "identity does not match"):
            self.preflight(phase="smoke")
        manifest["baseline_identity"]["mlx_version"] = "0.32.2"
        (candidate / "manifest.json").write_text(json.dumps(manifest))
        (candidate / "baseline-files.before.json").write_text("{}")
        with self.assertRaisesRegex(RuntimeError, "baseline-files.before.json"):
            self.preflight(phase="build")

    def test_resume_rejects_runtime_path_mismatch(self):
        candidate, manifest = self.prepared()
        manifest["candidate"] = str(self.modern)
        (candidate / "manifest.json").write_text(json.dumps(manifest))
        with self.assertRaisesRegex(RuntimeError, "runtime path does not match"):
            self.preflight(phase="smoke")

    def test_resume_requires_prepared_new_schema_manifest(self):
        self.output.mkdir(parents=True)
        with self.assertRaisesRegex(RuntimeError, "requires a prepared candidate manifest"):
            self.preflight(phase="build")
        (self.output / "manifest.json").write_text(json.dumps({"schema_version": 1, "baseline": str(self.baseline)}))
        with self.assertRaisesRegex(RuntimeError, "explicit baseline identity"):
            self.preflight(phase="build")

    def test_symlinks_cannot_redirect_outputs_or_runtime_mutations(self):
        link = self.root / ".build/production-link"
        link.symlink_to(self.root / "Dependencies", target_is_directory=True)
        with self.assertRaises(RuntimeError):
            self.preflight(output=link / "candidate", baseline=self.baseline)
        candidate, _ = self.prepared()
        for name in ("logs", "build", "status.json"):
            path = candidate / name
            path.symlink_to(self.root / "Dependencies", target_is_directory=True)
            with self.subTest(path=name), self.assertRaisesRegex(RuntimeError, "path escapes"):
                self.preflight(phase="build")
            path.unlink()

    def test_baseline_and_prepared_runtime_symlinks_are_rejected(self):
        (self.baseline / "alias.py").symlink_to(self.baseline / "support.py")
        with self.assertRaisesRegex(RuntimeError, "Baseline runtime contains a symlink"):
            self.preflight(baseline=self.baseline)
        (self.baseline / "alias.py").unlink()
        candidate, _ = self.prepared()
        (candidate / "IndexPython/alias.py").symlink_to(self.modern / "support.py")
        with self.assertRaisesRegex(RuntimeError, "candidate runtime contains a symlink"):
            self.preflight(phase="smoke")

    def test_cli_rejects_current_production_before_creating_output(self):
        before = self.tree()
        result = subprocess.run([sys.executable, "-B", str(self.script), "--phase", "prepare",
            "--baseline-runtime", str(self.modern), "--candidate-root", str(self.output)],
            capture_output=True, text=True, timeout=10)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("0.32.2", result.stderr)
        self.assertFalse(self.output.exists())
        self.assertEqual(self.tree(), before)

    def test_cli_valid_check_only_does_not_prepare_or_import_ml(self):
        before = self.tree()
        result = subprocess.run([sys.executable, "-B", str(self.script), "--phase", "prepare",
            "--baseline-runtime", str(self.baseline), "--candidate-root", str(self.output),
            "--check-baseline-only"], capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        receipt = json.loads(result.stdout)
        self.assertEqual(receipt["baseline"], str(self.baseline))
        self.assertFalse(receipt["mutations"])
        self.assertFalse(receipt["model_loaded"])
        self.assertFalse(self.output.exists())
        self.assertEqual(self.tree(), before)


if __name__ == "__main__":
    unittest.main()
