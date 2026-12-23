"""Two synthetic recognition files, served by the isolated loopback runner."""

import gzip
from hashlib import sha256
from http.server import BaseHTTPRequestHandler
import json
import plistlib
import socket
import threading
import time
import uuid


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


class GroupTrial:
    mode = "recognition"

    def __init__(self, root, body):
        self.root, self.body = root, body
        self.weights = gzip.compress(body, mtime=0)
        self.environment = {"KAT_TEST_GZIP_HASH": sha256(self.weights).hexdigest(),
                            "KAT_TEST_GZIP_SIZE": str(len(self.weights))}
        self.route = "/" + str(uuid.uuid4()).upper()
        self.errors = []
        self.starts = []
        self.weights_sent = False
        self.next_offset = None
        self.closed = threading.Event()
        self.restored = False
        self.lock = threading.Lock()

    def checkpoint(self, point):
        root = self.root()
        folder = root / "RecognitionPackages/kat-loopback-asr"
        models = root / "Models"
        transfer = root / "Downloads/kat-loopback-asr-tokens"
        receipt = json.loads((transfer / "transfer.json").read_bytes())
        state = receipt["state"]
        print("group", point, state["phase"], state["receivedBytes"], flush=True)
        require(not receipt["allowCellular"], "Cellular policy changed")
        if point == "begin":
            require(not self.weights_sent and not self.starts, "Unexpected transfer on entry")
            require(not folder.exists() and state["phase"] == "idle", "Expected an empty package")
            self.next_offset = 0
            return
        require((models / "kat-loopback-asr-weights.bin").read_bytes() == self.weights, "Verified part lost")
        require((transfer / "resume.data").exists() == (point == "paused"), "Wrong resume state")
        require(folder.exists() == (point == "restored"), "Premature or missing installation")
        if point == "paused":
            require(self.closed.wait(5), "Still connected after pause")
            require(state["phase"] == "paused" and state["receivedBytes"] == len(self.body) // 4, "Wrong pause")
            self.next_offset = len(self.body) // 4
        elif point == "cancelled":
            require(self.closed.wait(5), "Still connected after cancellation")
            require(state["phase"] == "idle" and state["receivedBytes"] == 0, "Cancel did not reset the part")
            require(not (models / "kat-loopback-asr-tokens.bin").exists(), "Partial file promoted")
            self.next_offset = 0
        elif point in ("assembling", "restored"):
            require(state["phase"] == "installed" and state["receivedBytes"] == len(self.body), "Part unfinished")
            require((models / "kat-loopback-asr-tokens.bin").read_bytes() == self.body, "Damaged part")
            if point == "restored":
                require(self.starts == [0, 0, 0, len(self.body) // 4], "Wrong retry/resume sequence")
                manifest = json.loads((folder / "receipt.json").read_bytes())
                files = {"tokens.bin": self.body, "model.tzf.gz": self.weights}
                require(manifest["id"] == "kat-loopback-asr" and len(manifest["files"]) == 2, "Wrong manifest")
                for part in manifest["files"]:
                    data = files.pop(part["path"])
                    require((folder / part["path"]).read_bytes() == data, "Wrong installed bytes")
                    require(part["byteCount"] == len(data) and part["sha256"] == sha256(data).hexdigest(),
                            "Wrong receipt")
                require(gzip.decompress((folder / "model.tzf.gz").read_bytes()) == self.body, "Wrong gzip data")
                print("group installed bytes", len(self.weights) + len(self.body), "after host inflation",
                      2 * len(self.body), "gzip", len(self.weights), flush=True)
                self.restored = True
        else:
            raise RuntimeError("Unknown group event")


class GroupSender(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        route, _, point = self.path.rpartition("/")
        trial = self.server.trials.get(route)
        if trial is None:
            self.send_error(404)
            return
        try:
            trial.checkpoint(point)
            self.send_response(204)
            self.end_headers()
        except Exception as error:
            trial.errors.append(str(error))
            self.send_error(409)

    def do_GET(self):
        route, _, name = self.path.rpartition("/")
        trial = self.server.trials.get(route)
        if trial is None or name not in ("weights", "tokens"):
            self.send_error(404)
            return
        weights = name == "weights"
        data = trial.weights if weights else trial.body
        with trial.lock:
            offset = 0 if weights else trial.next_offset
            expected_range = f"bytes={offset}-" if offset else None
            if (offset is None or self.headers.get("Range") != expected_range
                    or (weights and (trial.weights_sent or not (trial.starts or trial.next_offset == 0)))):
                trial.errors.append("Unrequested transfer, duplicate part or incorrect range")
                self.send_error(409)
                return
            if weights:
                trial.weights_sent = True
            else:
                trial.starts.append(offset)
                trial.next_offset = None
                trial.closed.clear()
        print("group GET", name, offset, "of", len(data), flush=True)
        self.send_response(206 if offset else 200)
        self.send_header("Content-Length", str(len(data) - offset))
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Connection", "close")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("ETag", '"' + sha256(data).hexdigest() + '"')
        if offset:
            self.send_header("Content-Range", f"bytes {offset}-{len(data)-1}/{len(data)}")
        self.end_headers()
        if weights or offset:
            self.wfile.write(data[offset:])
            return
        part = len(data) // 4
        self.wfile.write(data[:part - 16384])
        self.wfile.flush()
        time.sleep(2.5)
        self.wfile.write(data[part - 16384:part])
        self.wfile.flush()
        print("group partial", part + len(trial.weights), "of", len(data) + len(trial.weights), flush=True)
        self.connection.settimeout(100)
        try:
            if self.connection.recv(1) == b"":
                trial.closed.set()
        except ConnectionResetError:
            trial.closed.set()
        except socket.timeout:
            trial.errors.append("Timed out waiting for pause or cancel")


class PairTrial(GroupTrial):
    ids = {"east": "asr-tinyasr-en-ru-uk-v8", "latin": "asr-tinyasr-en-es-it-pt-v8"}

    def __init__(self, root, body, scenario):
        super().__init__(root, body)
        self.environment["KAT_TEST_ASR_PAIR"] = scenario
        self.selected, self.other = ("east", "latin") if scenario != "manual" else ("latin", "east")
        self.allowed = {}
        self.release = threading.Event()
        self.stopped = {name: threading.Event() for name in self.ids}

    def state(self, name):
        folder = self.root() / "Downloads" / ("kat-loopback-" + name)
        transfer = json.loads((folder / "transfer.json").read_bytes())
        require(not transfer["allowCellular"], "Cellular policy changed")
        state = transfer["state"]
        return state["phase"], state["receivedBytes"], (folder / "resume.data").is_file()

    def checkpoint(self, point):
        part = len(self.body) // 4
        installed = ("installed", len(self.body), False)
        paused = ("paused", part, True)
        running = ("downloading", part, False)
        if point == "both":
            for _ in range(60):
                if all(self.state(n) == running for n in self.ids):
                    break
                time.sleep(0.1)
        if point == "paused":
            deadline = time.monotonic() + 9
            require(self.stopped[self.selected].wait(4), "Selected transfer still connected")
        chosen, other = self.state(self.selected), self.state(self.other)
        print("pair", point, self.selected, chosen, self.other, other, flush=True)
        if point == "begin":
            require(not self.starts and chosen == other == ("idle", 0, False), "Unexpected download")
            self.allowed = {name: 0 for name in self.ids}
        elif point == "both":
            require(chosen == other == running, "Two concurrent requests required")
        elif point == "paused":
            require(chosen == paused and other == running, "Pausing one row also stopped its sibling")
            require(not self.stopped[self.other].is_set(), "Sibling disconnected")
            # Only read this disposable simulator app's queue metadata. Wait for deferred defaults writes.
            preferences = self.root().parents[1] / "Preferences/app.kattranslator.plist"
            setup = self.environment["KAT_TEST_ASR_PAIR"] != "manual"
            expected = {"kat-loopback-" + self.selected} if setup else set()
            owners = {"kat-loopback-" + n for n in self.ids} if setup else set()
            while True:
                saved = plistlib.loads(preferences.read_bytes())
                pending = set(saved.get("pendingRecognitionPackages", []))
                detached = set(saved.get("detachedSetupIDs", []))
                batch = json.loads(saved.get("currentDownloadBatch", b'{"ids":[]}'))
                checks = {
                    "pending": pending == {self.ids[self.other]},
                    "detached": detached == expected,
                    "setup pending": saved.get("downloadAllPending", False) == setup,
                    "batch": set(batch["ids"]) == owners,
                }
                if all(checks.values()):
                    break
                require(time.monotonic() < deadline,
                        "Missing persisted queue fields " + str([key for key, ok in checks.items() if not ok]))
                time.sleep(0.2)
            print("pair pending", sorted(pending), "detached", sorted(detached), "owned", len(batch["ids"]), flush=True)
            if self.environment["KAT_TEST_ASR_PAIR"] == "parallel":
                self.allowed = {self.selected: part}
            else:
                self.release.set()
        elif point == "resumed":
            require(chosen == installed and other == running, "Resumed package waited for its sibling")
            require(not self.stopped[self.other].is_set(), "Sibling disconnected during resume")
            self.release.set()
        elif point in ("sibling", "reopened", "restored"):
            require(chosen == (installed if point == "restored" else paused) and other == installed,
                    "Unrequested resume or incomplete sibling")
            for name in self.ids:
                folder = self.root() / "RecognitionPackages" / self.ids[name]
                if name == self.selected and point != "restored":
                    require(not folder.exists(), "Paused package was installed")
                else:
                    require((folder / "test.bin").read_bytes() == self.body, "Damaged package")
            if point == "reopened":
                self.allowed = {self.selected: part}
            if point == "restored":
                require(len(self.starts) == 3 and self.starts[-1] == (self.selected, part), "Wrong resume range")
                self.restored = True
        else:
            raise RuntimeError("Unknown pair checkpoint")


class PairSender(GroupSender):
    def do_GET(self):
        route, _, name = self.path.rpartition("/")
        trial = self.server.trials.get(route)
        if trial is None or name not in trial.ids:
            self.send_error(404)
            return
        with trial.lock:
            offset = trial.allowed.pop(name, None)
            if offset is None or self.headers.get("Range") != (f"bytes={offset}-" if offset else None):
                trial.errors.append("Unrequested transfer or wrong range for " + name)
                self.send_error(409)
                return
            trial.starts.append((name, offset))
        data = trial.body
        print("pair GET", name, offset, flush=True)
        self.send_response(206 if offset else 200)
        self.send_header("Content-Length", str(len(data) - offset))
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Connection", "close")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("ETag", '"' + sha256(data).hexdigest() + '"')
        if offset:
            self.send_header("Content-Range", f"bytes {offset}-{len(data)-1}/{len(data)}")
        self.end_headers()
        if offset:
            self.wfile.write(data[offset:])
            return
        part = len(data) // 4
        self.wfile.write(data[:part - 16384])
        self.wfile.flush()
        time.sleep(2.5)
        self.wfile.write(data[part - 16384:part])
        self.wfile.flush()
        self.connection.settimeout(0.2)
        for _ in range(450):
            if name == trial.other and trial.release.is_set():
                self.wfile.write(data[part:])
                return
            try:
                if not self.connection.recv(1):
                    trial.stopped[name].set()
                    return
            except ConnectionResetError:
                trial.stopped[name].set()
                return
            except socket.timeout:
                pass
        trial.errors.append("Timed out waiting for row pause")
