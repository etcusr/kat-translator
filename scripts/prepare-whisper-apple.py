"""Prepare the pinned whisper.cpp source for Apple builds, without editing vendor."""
from pathlib import Path
import json
import shutil
import subprocess
import sys
from kat_whisper_window import reuse_first_window

ROOT = Path(__file__).resolve().parents[1]
UPSTREAM = ROOT / "Dependencies/vendor/whisper.cpp"


def prepare(destination):
    revision = json.loads((ROOT / "Dependencies/whisper.lock.json").read_text())["commit"]
    if subprocess.check_output(["git", "-C", UPSTREAM, "rev-parse", "HEAD"], text=True).strip() != revision:
        raise ValueError("Unexpected whisper revision")
    source = (UPSTREAM / "src/whisper.cpp").read_text()
    if source != subprocess.check_output(["git", "-C", UPSTREAM, "show", "HEAD:src/whisper.cpp"], text=True):
        raise ValueError("Use unmodified whisper sources")
    source = reuse_first_window(source)
    destination.mkdir(parents=True, exist_ok=True)
    # Copy only tracked build inputs. Omit the checkout, weights and examples.
    paths = subprocess.check_output(["git", "-C", UPSTREAM, "ls-files", "-z"]).decode()
    for name in paths.split("\0"):
        if not name or ("/" in name and not name.startswith(("src/", "ggml/", "include/", "cmake/", "bindings/javascript/package-tmpl.json"))):
            continue
        path = destination / name
        path.parent.mkdir(parents=True, exist_ok=True)
        if name == "src/whisper.cpp":
            if not path.is_file() or path.read_text() != source:
                path.write_text(source)
        elif not path.exists() or path.read_bytes() != (UPSTREAM / name).read_bytes():
            shutil.copyfile(UPSTREAM / name, path)


if __name__ == "__main__":
    prepare(Path(sys.argv[1]))
