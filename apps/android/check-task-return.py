#!/usr/bin/env python3
"""Exercise the acceptance app from outside its process. Use a disposable, offline AOSP emulator."""
import json
import os
import re
import subprocess
import time
import xml.etree.ElementTree as ET

BASE = "org.openoffline.translator.android"
APP = BASE + ".acceptance"
SENDER = APP + ".test"
SAMPLE = "Coffee costs five dollars."
TRANSLATED = "Кофе стоит пять долларов."
SERIAL = os.environ.get("ANDROID_SERIAL", "")


def check(condition, message):
    if not condition:
        raise RuntimeError(message)


def shell(*args):
    return subprocess.check_output(
        ["adb", "-s", SERIAL, "shell", *args], timeout=45, encoding="utf8"
    ).strip()


def check_emulator():
    check(re.fullmatch(r"emulator-\d+", SERIAL), "Select a disposable emulator with ANDROID_SERIAL")
    for key, value in {"ro.kernel.qemu": "1", "ro.hardware": "ranchu", "ro.build.version.sdk": "36",
                       "ro.product.cpu.abi": "arm64-v8a"}.items():
        check(shell("getprop", key) == value, "Expected AOSP 36 ARM64 emulator")
    check(shell("cmd", "connectivity", "airplane-mode") == "enabled", "Enable airplane mode")
    check("Active default network: none" in shell("dumpsys", "connectivity"), "Disconnect network")
    check("TaskReturnSender" in shell("cmd", "package", "resolve-activity", "--brief", "-n", f"{SENDER}/{BASE}.TaskReturnSender"), "Install matching test APK")
    package = shell("dumpsys", "package", APP)
    for permission in ["CAMERA", "RECORD_AUDIO", "POST_NOTIFICATIONS"]:
        check(f"android.permission.{permission}: granted=false" in package, "Expected denied " + permission)
    print(shell("grep", "MemTotal", "/proc/meminfo"), "offline, all three permissions denied")


def preferences():
    # Only the disposable acceptance app, no files or text from other apps. Never log preference values.
    root = ET.fromstring(shell("run-as", APP, "cat", "shared_prefs/kat.xml"))
    return {n.get("name"): n.get("value", n.text) for n in root}


def rows():
    return json.loads(preferences().get("history", "[]"))


def settings(record):
    values = preferences()
    expected = {
        "setup.completed": "true", "translationModel": "vox", "memorySaving": "false",
        "automaticModelLoad": "true", "historyRecordText": str(record).lower(),
        "automaticSpeechText": "false", "dialog.twoWay": "false", "source": "en", "target": "ru",
        "chatgpt.mode": "OFFLINE"
    }
    defaults = {"memorySaving": "false", "automaticModelLoad": "true", "historyRecordText": "true",
                "automaticSpeechText": "false", "dialog.twoWay": "true", "source": "ru", "target": "en",
                "chatgpt.mode": "OFFLINE"}
    for key, value in expected.items():
        check(values.get(key, defaults.get(key)) == value, "Unexpected setting " + key)


def tree():
    xml = subprocess.check_output(
        ["adb", "-s", SERIAL, "exec-out", "uiautomator", "dump", "/dev/tty"], timeout=45, encoding="utf8"
    )
    if "</hierarchy>" not in xml:
        return []
    nodes = [n.attrib for n in ET.fromstring(xml.split("</hierarchy>")[0] + "</hierarchy>").iter("node")]
    check(not any("permissioncontroller" in n["package"] for n in nodes), "Unexpected permission prompt")
    return nodes


def find(nodes, label):
    return next((n for n in nodes if label in (n["text"], n["content-desc"])), None)


def screen(label, package=APP):
    start = time.monotonic()
    while True:
        nodes = tree()
        if label is None:
            if any(n["package"] == package for n in nodes):
                return nodes
        elif (node := find(nodes, label)) and node["package"] == package:
            return nodes
        if time.monotonic() - start > 30:
            raise RuntimeError("Missing " + (label or package) + " at " + shell(
                "dumpsys activity activities | grep topResumedActivity | head -1").split(" u0 ")[-1].split(" ")[0])


def bounds(node):
    return tuple(map(int, re.findall(r"-?\d+", node["bounds"])))


def tap(node):
    check(node is not None, "Missing node")
    a, b, c, d = bounds(node)
    shell("input", "tap", str((a + c) // 2), str((b + d) // 2))


def click(label, package=APP):
    tap(find(screen(label, package), label))
    time.sleep(.45)


def key(name):
    shell("input", "keyevent", name)
    time.sleep(.8)


def pid():
    return shell(f"pidof {APP} || true")


def pss():
    return int(re.search(r"TOTAL PSS:\s+(\d+)", shell("dumpsys", "meminfo", APP))[1]) / 1024


def kill_background():
    before = pid()
    check(before, "Expected running translator")
    shell("am", "kill", APP)
    for _ in range(20):
        if not pid():
            break
        time.sleep(.15)
    check(not pid(), "The acceptance process survived am kill")
    reason = shell(f"dumpsys activity exit-info {APP} | grep reason= | head -1")
    check("KILL BACKGROUND" in reason, "Expected deterministic KILL BACKGROUND")
    return before


def recent(kill):
    key("HOME")
    before = kill_background() if kill else pid()
    key("APP_SWITCH")
    cards = [n for n in tree() if n["resource-id"] == "com.android.launcher3:id/snapshot"]
    check(cards, "No AOSP overview card")
    top = max(cards, key=lambda n: bounds(n)[2] - bounds(n)[0])
    check(top["content-desc"] in {"Kat Acceptance", "Offline sample", SENDER + " Offline sample"}, "Unexpected recent task")
    tap(top)
    nodes = screen("Translate")
    check(bool(pid()) and ((pid() != before) == kill), "Unexpected process after task return")
    check(find(nodes, "Russian") and find(nodes, "English"), "Missing language pair")
    return nodes


def toggle(label, enabled):
    nodes = screen(label)
    text = find(nodes, label)
    x1, y1, x2, y2 = bounds(text)
    # The visible label must belong to one enabled, focusable switch. Tap the label itself.
    switches = []
    for node in nodes:
        left, top, right, bottom = bounds(node)
        if node["checkable"] == "true" and left <= x1 and right >= x2 and top <= y1 and bottom >= y2:
            switches.append(node)
    check(len(switches) == 1, "Expected a single labelled switch for " + label)
    switch = switches[0]
    check(all(switch[key] == "true" for key in ("enabled", "clickable", "focusable")), "Inactive switch")
    check(switch["checked"] == str(not enabled).lower(), "Unexpected switch state")
    tap(text)
    time.sleep(.45)


def toggle_history(enabled):
    click("Settings")
    click("Translation history")
    toggle("Save translation text", enabled)
    click("Done")
    settings(enabled)


def normal():
    shell("am", "start", "-W", "-f", "0x10008000", "-a", "android.intent.action.MAIN",
          "-c", "android.intent.category.LAUNCHER", "-n", f"{APP}/{BASE}.MainActivity")
    click("Text")
    screen("Translate")
    # Use a non-default directed pair to distinguish real restoration from a fresh install.
    if preferences().get("source", "ru") == "ru":
        click("Swap languages")
    if preferences().get("historyRecordText") == "false":
        toggle_history(True)
    settings(True)
    previous = rows()
    click("Original text")
    shell("input", "text", SAMPLE.replace(" ", "%s"))
    button = find(screen("Translate"), "Translate")
    start = time.monotonic()
    tap(button)
    while time.monotonic() - start < 30:
        saved = rows()
        if saved and (not previous or saved[0]["id"] != previous[0]["id"]):
            break
        time.sleep(.08)
    elapsed = round((time.monotonic() - start) * 1000)
    check(saved and saved[0]["original"] == SAMPLE and saved[0]["translated"] == TRANSLATED
          and (not previous or saved[0]["id"] != previous[0]["id"]), "Expected a completed offline translation")
    screen(TRANSLATED)
    print(f"Launcher, first tap to observed history write {elapsed} ms, post-result PSS {pss():.1f} MiB")
    for killed in (False, True):
        nodes = recent(killed)
        check(find(nodes, SAMPLE) and find(nodes, TRANSLATED), "Missing saved result")
        check(saved == rows(), "A duplicate or altered history row appeared")
        settings(True)
        print("Return after", "am kill" if killed else "Home", "pair, model, completed result and history OK")

    # Editing a completed translation invalidates the saved row even with history enabled.
    click("Clear original")
    click("Original text")
    shell("input", "text", "UnsentDraft")
    key("BACK")
    nodes = recent(True)
    check(not find(nodes, "UnsentDraft") and not find(nodes, SAMPLE) and not find(nodes, TRANSLATED),
          "An unsent draft or stale result returned")
    check(saved == rows(), "Editing a draft added history")
    print("History enabled, unsent edit discarded without restoring stale translation")
    toggle_history(False)
    click("Voice")

    for cold in (True, False):
        click("Open audio file…")
        # Wait for the provider's actual window, not the outgoing animation of the Voice tab.
        screen(None, "com.android.documentsui")
        before = kill_background() if cold else pid()
        key("BACK")
        screen("Open audio file…")
        check(bool(pid()) and ((pid() != before) == cold), "Unexpected process after picker cancellation")
        check(saved == rows(), "Picker cancellation changed history")
        settings(False)
    print("OpenDocument background process death, cancellation, retry and second cancellation OK")
    key("BACK")
    return saved


def external(saved):
    shell("am", "start", "-W", "-n", f"{SENDER}/{BASE}.TaskReturnSender")
    click("Share sample", SENDER)
    nodes = screen("Translate")
    check(find(nodes, SAMPLE) and not find(nodes, TRANSLATED), "Expected untouched ACTION_SEND sample")
    click("Translate")
    screen(TRANSLATED)
    print(f"ACTION_SEND, explicit translation, post-result PSS {pss():.1f} MiB")
    nodes = recent(False)
    check(find(nodes, SAMPLE) and find(nodes, TRANSLATED), "Lost live text on Home")
    click("Show full text")
    screen(SAMPLE)
    nodes = recent(True)
    check(not find(nodes, SAMPLE) and not find(nodes, TRANSLATED), "Private text or launch intent replayed")
    settings(False)
    check(saved == rows(), "Text saved with history disabled")
    key("BACK")
    click("Share sample", SENDER)
    nodes = screen("Translate")
    check(find(nodes, SAMPLE) and not find(nodes, TRANSLATED), "Repeat share submitted automatically")
    check(saved == rows(), "Unexpected history after second share")
    print("History off, live text survived Home, private reader closed on am kill, Back and repeat share OK")
    toggle_history(True)
    click("Swap languages")
    toggle("Two-way translation", True)
    key("BACK")
    screen("Share sample", SENDER)
    key("BACK")


if __name__ == "__main__":
    check_emulator()
    external(normal())
    check_emulator()
    print("PASS. Android reported KILL BACKGROUND. No low-memory kill was simulated or inferred.")
