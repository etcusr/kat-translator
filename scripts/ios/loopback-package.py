"""Host the disposable Kat simulator's synthetic package on IPv4 loopback only."""

from functools import lru_cache
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import plistlib
import re
import socket
import subprocess
import sys
import threading
import time
import uuid

BODY = bytes(range(256)) * 4096
PART = len(BODY) // 4
DIGEST = sha256(BODY).hexdigest()
BUSY = b"Unavailable\n"
WATCH = os.environ.get("KAT_TEST_PROGRESS") == "1"
SCENARIOS = ("drop", "pause", "cancel") if WATCH else ("drop", "cancel", "pause")


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def capture(*args):
    return subprocess.check_output(args, text=True, timeout=12).strip()


def simulator(directory):
    root = Path(__file__).resolve().parents[2] / ".build"
    require(directory.parent == root and directory.name.startswith("loopback-package."), "Wrong build root")
    devices = json.loads(capture("xcrun", "simctl", "list", "devices", "-j"))["devices"]
    matches = [item["udid"] for group in devices.values() for item in group
               if item["name"] == "Kat loopback " + directory.name and item["state"] == "Booted"]
    require(len(matches) == 1, "Expected the new loopback simulator for this run")
    return matches[0]


@lru_cache(maxsize=1)
def model_root(sim):
    # This runner keeps one installation. Resolve its container just once.
    data = capture("xcrun", "simctl", "get_app_container", sim, "app.kattranslator", "data")
    require(data and sim in data, "Unexpected data container")
    return Path(data) / "Library/Application Support/OfflineTranslator"


class Trial:
    def __init__(self, sim, mode):
        self.sim = sim
        self.mode = mode
        self.model = "kat-loopback-" + mode
        self.route = "/" + str(uuid.uuid4()).upper()
        self.drop = threading.Event()
        self.closed = threading.Event()
        self.advance = threading.Event()
        self.finish = threading.Event()
        self.lock = threading.Lock()
        self.allowed = 0
        self.starts = []
        self.automatic = 0
        self.errors = []
        self.began = None
        self.restored = False
        self.previous = {"kat-loopback-" + m + ".bin" for m in SCENARIOS[:SCENARIOS.index(mode)]}

    def paths(self):
        root = model_root(self.sim)
        return root / "Downloads" / self.model, root / "Models"

    def check(self, point):
        transfer, models = self.paths()
        record = json.loads((transfer / "transfer.json").read_bytes())
        state = record["state"]
        print(self.mode, point, state["phase"], state["generation"], state["receivedBytes"], flush=True)
        require(not record["allowCellular"], "Cellular data changed")
        require(not [*transfer.glob("staging-*.bin")], "Unexpected staging file")
        # A background session can retry a truncated response within generation 1.
        dropped = ("failed", 1, len(BUSY)) if self.automatic else ("restartRequired", 1, PART)
        expected = {"start": ("idle", 0, 0),
                    "retry": {"cancel": ("idle", 2, 0), "drop": dropped,
                              "pause": ("paused", 1, PART)}[self.mode],
                    "restored": ("installed", 3 if self.mode == "cancel" else 2, len(BODY))}[point]
        require((state["phase"], state["generation"], state["receivedBytes"]) == expected, "Wrong receipt")
        resumed = point == "retry" and self.mode == "pause"
        require((transfer / "resume.data").exists() == resumed, "Wrong resume data state")
        if self.mode == "drop" and point == "retry":
            expected_error = ("Сервер вернул HTTP 503. Попробуйте позже." if self.automatic
                              else "Файл скачан не полностью. Попробуйте скачать модель заново.")
            require(state.get("error") == expected_error, "Unexpected localized interruption message")
        else:
            require(not state.get("error"), "Stale error after recovery")
        present = {p.name for p in models.glob("kat-loopback-*.bin")}
        expected_files = self.previous | ({self.model + ".bin"} if point == "restored" else set())
        require(present == expected_files, "Wrong set of installed packages")
        for name in sorted(present):
            package = models / name
            require(package.read_bytes() == BODY, "Damaged synthetic package")
            require(json.loads(package.with_suffix(".json").read_bytes())["sha256"] == DIGEST, "Wrong model receipt")
        if point == "restored":
            print(self.mode, "verified", *sorted(present), flush=True)
        file = models / (self.model + ".bin")
        receipt = models / (self.model + ".json")
        installed = point == "restored"
        require(file.exists() == receipt.exists() == installed, "Wrong installation state")
        if installed:
            require(sha256(file.read_bytes()).hexdigest() == DIGEST, "Wrong installed bytes")


class Sender(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        trial = self.server.trials.get(self.path.rpartition("/")[0])
        if not trial:
            self.send_error(404)
            return
        try:
            if self.path == trial.route + "/begin":
                require(trial.began is None, "Duplicate trial")
                trial.began = time.monotonic()
            elif self.path == trial.route + "/start":
                require(trial.allowed == 0 and not trial.starts, "Premature download")
                trial.check("start")
                trial.allowed = 1
            elif self.path == trial.route + "/advance" and WATCH and trial.mode == "drop":
                trial.advance.set()
            elif self.path == trial.route + "/finish" and WATCH and trial.mode == "drop":
                trial.finish.set()
            elif self.path == trial.route + "/drop" and (trial.mode == "drop" or (WATCH and trial.mode == "cancel")):
                require(trial.starts == [0], "Missing first transfer")
                trial.drop.set()
            elif self.path == trial.route + "/retry":
                require(trial.closed.wait(6), "First connection was not closed")
                require(trial.starts == [0] and trial.allowed == 1, "Unexpected user download count")
                if WATCH and trial.mode == "cancel":
                    require(trial.automatic > 0, "No reconnect after the initial socket closed")
                trial.check("retry")
                trial.allowed = 2
            elif self.path == trial.route + "/restored":
                expected = [0, PART if trial.mode == "pause" else 0]
                require(trial.starts == expected, "Unexpected user transfer offsets")
                trial.check("restored")
                trial.restored = True
                print(trial.mode, "elapsed", round(time.monotonic() - trial.began, 3), "seconds", flush=True)
            else:
                self.send_error(404)
                return
            self.send_response(204)
            self.end_headers()
        except Exception as error:
            trial.errors.append(str(error))
            self.send_error(409)

    def do_GET(self):
        trial = self.server.trials.get(self.path)
        if not trial:
            self.send_error(404)
            return
        with trial.lock:
            attempt = trial.allowed
            match = re.fullmatch(r"bytes=(\d+)-", self.headers.get("Range", ""))
            offset = int(match[1]) if match else 0
            if attempt == 1 and WATCH and trial.mode == "cancel" and trial.drop.is_set():
                trial.automatic += 1
                print("cancel reconnect", trial.automatic, "no HTTP response",
                      round(time.monotonic() - trial.began, 2), flush=True)
                self.connection.shutdown(socket.SHUT_WR)
                return
            if attempt == 1 and trial.drop.is_set() and not trial.automatic and not offset:
                # A dropped connection alone may be retried for days. Simulate a
                # temporarily unavailable server after its first interrupted reply.
                trial.automatic += 1
                print(trial.mode, "automatic GET offset", offset, "HTTP 503", flush=True)
                self.send_response(503)
                self.send_header("Content-Length", str(len(BUSY)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(BUSY)
                return
            if attempt == len(trial.starts) + 1 and offset <= PART:
                trial.starts.append(offset)
                print(trial.mode, "GET", attempt, "offset", offset, flush=True)
            else:
                trial.errors.append("Request outside explicit action")
                self.send_error(409)
                return
        self.send_response(206 if offset else 200)
        self.send_header("Content-Length", str(len(BODY) - offset))
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Connection", "close")
        if trial.mode == "pause":
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("ETag", '"' + DIGEST + '"')
        if offset:
            self.send_header("Content-Range", f"bytes {offset}-{len(BODY)-1}/{len(BODY)}")
        self.end_headers()
        if WATCH and attempt == 2 and trial.mode == "drop":
            # The retry is a healthy slow transfer. Keep the last chunk for
            # the UI to confirm that progress still advances after 40 seconds.
            step = len(BODY) // 8
            for i in range(7):
                if i:
                    time.sleep(7)
                self.wfile.write(BODY[i * step:(i + 1) * step])
                self.wfile.flush()
                print("drop slow sent", (i + 1) * step, round(time.monotonic() - trial.began, 2), flush=True)
            held = time.monotonic()
            if not trial.advance.wait(53):
                trial.errors.append("No UI checkpoint during delivery gap")
                return
            boundary = 7 * step + step // 2
            self.wfile.write(BODY[7 * step:boundary])
            self.wfile.flush()
            print("drop advanced to", boundary, "after", round(time.monotonic() - held, 2), "seconds", flush=True)
            if trial.finish.wait(24):
                self.wfile.write(BODY[boundary:])
            return
        if attempt == 2:
            self.wfile.write(BODY[offset:])
            return
        # A single burst can leave the last visible progress callback at 128 KiB.
        # Pace a short final chunk so reaching the checkpoint is observable.
        boundary = PART - 16_384
        self.wfile.write(BODY[:boundary])
        self.wfile.flush()
        time.sleep(2.5)
        self.wfile.write(BODY[boundary:PART])
        self.wfile.flush()
        print(trial.mode, "sent", PART, flush=True)
        if trial.mode == "drop" or (WATCH and trial.mode == "cancel"):
            if trial.drop.wait(50):
                self.connection.shutdown(socket.SHUT_WR)
                print(trial.mode, "truncated socket after", PART, flush=True)
                trial.closed.set()
        else:
            self.connection.settimeout(100 if WATCH else 50)
            try:
                if self.connection.recv(1) == b"":
                    trial.closed.set()
            except ConnectionResetError:
                trial.closed.set()
            except socket.timeout:
                trial.errors.append("Timed out waiting for client cancellation")


def run(directory):
    # Another checkout may have started building after our build finished.
    for _ in range(60):
        if subprocess.run(["pgrep", "-x", "xcodebuild"], stdout=subprocess.DEVNULL).returncode == 1:
            break
        time.sleep(3)
    else:
        raise RuntimeError("Xcode is still busy")
    sim = simulator(directory)
    if os.environ.get("KAT_TEST_RECOGNITION") == "1":
        from recognition_package import GroupTrial, GroupSender
        pair = os.environ.get("KAT_TEST_ASR_PAIR")
        if pair:
            from recognition_package import PairTrial, PairSender
            require(pair in ("setup", "manual", "parallel"), "Invalid pair scenario")
            trials = [PairTrial(lambda: model_root(sim), BODY, pair)]
            handler = PairSender
        else:
            trials = [GroupTrial(lambda: model_root(sim), BODY)]
            handler = GroupSender
        test = "testSettingsRecognitionPackage"
    else:
        trials = [Trial(sim, mode) for mode in SCENARIOS]
        handler, test = Sender, "testSettingsTransferRetry"
    products = directory / "dd/Build/Products"
    original, = products.glob("OfflineTranslator*.xctestrun")
    bundle = directory / "transfers.xcresult"
    require(not bundle.exists(), "Result already exists")
    with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        server.trials = {trial.route: trial for trial in trials}
        config = plistlib.loads(original.read_bytes())
        # One runner launches Kat repeatedly without reinstalling the target.
        runner = config["TranslatorUITests"]["EnvironmentVariables"]
        runner["KAT_TEST_PORT"] = str(server.server_port)
        runner["KAT_TEST_PROGRESS"] = "1" if WATCH else "0"
        for trial in trials:
            runner["KAT_TEST_ROUTE_" + trial.mode] = trial.route[1:]
            if trial.mode == "recognition":
                runner.update(trial.environment)
        runfile = products / "Loopback.xctestrun"
        runfile.write_bytes(plistlib.dumps(config))
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            result = subprocess.run([
                "xcodebuild", "test-without-building", "-xctestrun", str(runfile),
                "-destination", "platform=iOS Simulator,id=" + sim, "-parallel-testing-enabled", "NO",
                "-test-timeouts-enabled", "YES", "-maximum-test-execution-time-allowance", "510" if WATCH else "420",
                "-default-test-execution-time-allowance", "490" if WATCH else "400", "-collect-test-diagnostics", "never",
                "-only-testing:TranslatorUITests/TranslatorUITests/" + test,
                "-resultBundlePath", str(bundle)], timeout=570 if WATCH else 480)
        finally:
            server.shutdown()
            worker.join(2)
        for trial in trials:
            require(not trial.errors, str(trial.errors))
        result.check_returncode()
        summary = json.loads(capture("xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle))
        require(summary["passedTests"] == summary["totalTestCount"] == 1, "Missing UI test")
        for trial in trials:
            require(trial.restored, "Missing post-launch verification")
            print("PASS", trial.mode, "GET offsets", trial.starts, "SHA-256", DIGEST)


if __name__ == "__main__":
    run(Path(sys.argv[1]).resolve(strict=True))
