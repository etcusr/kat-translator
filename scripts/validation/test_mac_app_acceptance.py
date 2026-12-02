"""CPU-only reproduction of the two fixture corrections; no model inference."""
from pathlib import Path
import hashlib
import json
import runpy
import tempfile
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
helper = ROOT / "scripts/research/mac-index-runtime/prepare_app_acceptance.py"
ns = runpy.run_path(str(helper))

class FixtureCorrections(unittest.TestCase):
    def test_option_flags_do_not_override_defaults_suites(self):
        with tempfile.TemporaryDirectory(prefix="KatMLXAcceptance-cpu-") as directory:
            scheme = Path(directory) / "Scheme"
            scheme.write_text("<Scheme><TestAction><Testables/></TestAction></Scheme>")
            ns["configure_scheme"](scheme, {"TMPDIR": "/owned/tmp/", "KAT_APP_ACCEPTANCE": "1"})
            action = ET.parse(scheme).getroot().find("TestAction")
            arguments = [x.attrib["argument"] for x in action.find("CommandLineArguments")]
            self.assertNotIn("-macExperimentalTranslationChunks", arguments)
            self.assertNotIn("-macExperimentalTranslationGlossary", arguments)
            self.assertIn("-automaticModelLoad", arguments)
            self.assertEqual(action.attrib["shouldUseLaunchSchemeArgsEnv"], "NO")
            self.assertEqual({x.attrib["key"]: x.attrib["value"] for x in action.find("EnvironmentVariables")}["TMPDIR"], "/owned/tmp/")

    def fixture(self, directory):
        root = Path(directory)
        model = root / "model"
        model.mkdir()
        names = ["model.safetensors", "config.json", "tokenizer.json", "tokenizer_config.json",
                 "generation_config.json", "model.safetensors.index.json", "chat_template.jinja", "LICENSE"]
        catalog = []
        for index, name in enumerate(names):
            content = ("public synthetic fixture " + str(index)).encode()
            (model / name).write_bytes(content)
            catalog.append({"path": name, "byteCount": len(content), "sha256": hashlib.sha256(content).hexdigest()})
        return root / "test-data", model, catalog

    def test_catalog_seed_matches_real_package_schema_and_is_independent(self):
        with tempfile.TemporaryDirectory(prefix="KatMLXAcceptance-cpu-") as directory:
            data, model, catalog = self.fixture(directory)
            result = ns["seed_catalog"](data, model, catalog)
            target = Path(result["destination"])
            self.assertEqual(target.parent.parent.resolve(), data.resolve())
            package = json.loads((target / "receipt.json").read_text())
            self.assertEqual(package, {"id": target.name, "archiveRoot": target.name, "files": catalog})
            self.assertFalse(result["verification_cache_seeded"])
            self.assertFalse((target.parent / (target.name + ".verified.json")).exists())
            self.assertEqual(set(result["model_sha256"]), {x["path"] for x in catalog})
            self.assertEqual(len(list(target.iterdir())), 9)
            before = (model / "model.safetensors").read_bytes()
            (target / "model.safetensors").write_bytes(b"changed owned clone")
            self.assertEqual((model / "model.safetensors").read_bytes(), before)

    def test_catalog_seed_refuses_overwrite(self):
        with tempfile.TemporaryDirectory(prefix="KatMLXAcceptance-cpu-") as directory:
            data, model, catalog = self.fixture(directory)
            result = ns["seed_catalog"](data, model, catalog)
            before = (Path(result["destination"]) / "receipt.json").read_bytes()
            with self.assertRaises(RuntimeError):
                ns["seed_catalog"](data, model, catalog)
            self.assertEqual((Path(result["destination"]) / "receipt.json").read_bytes(), before)

    def test_catalog_seed_rejects_wrong_hash(self):
        with tempfile.TemporaryDirectory(prefix="KatMLXAcceptance-cpu-") as directory:
            data, model, catalog = self.fixture(directory)
            catalog[0]["sha256"] = "0" * 64
            with self.assertRaises(RuntimeError):
                ns["seed_catalog"](data, model, catalog)

if __name__ == "__main__":
    unittest.main(verbosity=2)
