"""Check Kat galleries in Chromium. Requires Playwright and its Chromium build."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import re
from threading import Thread

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[2]
SITE = ROOT / "site"
DEVICES = {"iphone", "iphone-duo", "ipad", "android", "mac", "windows"}


class Handler(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def copyfile(self, source, outputfile):
        try:
            super().copyfile(source, outputfile)
        except (BrokenPipeError, ConnectionResetError):
            pass  # Closing a dialog cancels the video transfer.


def check_readme(path):
    text = path.read_text(encoding="utf-8")
    videos, shots = re.findall(r"<details>(.*?)</details>", text, re.S)
    assert "#download" in text.split("<details>")[0]
    assets = re.findall(r"^https://github\.com/user-attachments/assets/([0-9a-f-]{36})$", videos, re.M)
    assert len(set(assets)) == len(assets) == 9
    assert text.count("/user-attachments/assets/") == len(assets)
    assert text.count("<img ") == shots.count("<img ") > 0
    assert ".mp4" not in text
    for p in re.findall(r'(?:src|href)="(site/assets/[^"]+)"', shots):
        assert (ROOT / p).is_file(), p


def check_wave(page, base):
    page.goto(f"{base}/?platform=iphone")
    wave = page.locator("canvas.sound")
    assert wave.get_attribute("aria-hidden") == "true"
    page.wait_for_function("""() => {
        const c = document.querySelector('.sound');
        const row = c.getContext('2d').getImageData(0, c.height / 2, c.width, 1);
        return row.data.some(channel => channel > 0);
    }""", timeout=3000)
    assert page.locator(".rear").evaluate("img => getComputedStyle(img).opacity === '1'")

    def snapshot():
        return wave.evaluate("c => c.toDataURL()")

    def expect_motion():
        page.wait_for_function("before => document.querySelector('.sound').toDataURL() !== before",
                               arg=snapshot(), timeout=3000)

    def expect_still():
        # Let the visibility observer run before comparing two frames.
        page.evaluate("() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)))")
        before = snapshot()
        page.wait_for_timeout(150)
        assert before == snapshot()

    expect_still()
    page.emulate_media(reduced_motion="no-preference")
    expect_motion()
    page.evaluate("window.scrollTo(0, document.body.scrollHeight)")
    expect_still()
    page.evaluate("window.scrollTo(0, 0)")
    expect_motion()
    page.emulate_media(reduced_motion="reduce")
    expect_still()


def check_route(page, base, lang, route):
    page.goto(f"{base}/{route}?language={lang}&platform=windows")
    assert set(page.locator("[data-platform]").evaluate_all(
        "buttons => buttons.map(b => b.dataset.platform)")) == DEVICES
    assert not page.locator("video").count()
    assert not page.evaluate("performance.getEntriesByType('resource').some(r => r.name.includes('.mp4'))")
    for device in sorted(DEVICES):
        page.locator(f'[data-platform="{device}"]').click()
        assert page.locator('[data-platform][aria-pressed=true]').get_attribute("data-platform") == device
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        assert page.locator(".shot img").count() > 0
        for img in page.locator(".shot img").all():
            img.scroll_into_view_if_needed()
            img.evaluate("i => i.decode()")
            assert img.evaluate("""i => i.alt && i.naturalWidth == i.getAttribute('width')
                                   && i.naturalHeight == i.getAttribute('height')"""), img.get_attribute("src")
        page.locator(".shot").first.click()
        image = page.locator("dialog[open] img")
        first = page.locator(".shot img").first.get_attribute("src")
        assert image.get_attribute("src") == first
        page.keyboard.press("ArrowRight")
        assert image.get_attribute("src") != first
        image.evaluate("i => i.decode()")
        page.keyboard.press("Escape")
        clips = page.locator(".clip").all()
        assert clips, device
        for clip in clips:
            before = page.url
            clip.click()
            assert page.url == before and not page.locator("dialog[open]").count()
            movie = page.locator("#inline-player video")
            assert movie.get_attribute("src") == clip.get_attribute("data-src")
            page.wait_for_function("""() => {
              const v = document.querySelector('#inline-player video');
              return v && v.controls && v.playsInline && !v.paused && v.currentTime > 0;
            }""", timeout=6000)
            assert movie.evaluate("v => Math.abs(v.videoWidth / v.videoHeight - v.clientWidth / v.clientHeight) < .02")
            assert movie.evaluate("v => Math.round(v.duration)") == int(clip.locator("time").inner_text().split(":")[1])
            page.locator("#inline-player button").click()
            assert not page.locator("video").count()


def main():
    for path in ["README.md", "README.ru.md"]:
        check_readme(ROOT / path)
    with ThreadingHTTPServer(("127.0.0.1", 0), partial(Handler, directory=SITE)) as server:
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            with sync_playwright() as pw:
                browser = pw.chromium.launch()
                page = browser.new_page(reduced_motion="reduce")
                errors = []
                page.on("pageerror", lambda error: errors.append(str(error)))
                check_wave(page, f"http://127.0.0.1:{server.server_port}")
                for lang in ("en", "ru", "es", "tr"):
                    for width in (390, 1366):
                        page.set_viewport_size({"width": width, "height": 844})
                        guide = "index" if lang == "en" else lang
                        page.goto(f"http://127.0.0.1:{server.server_port}/guide/{guide}.html")
                        video = page.locator("video.showreel")
                        assert video.evaluate("v => v.playsInline && v.preload === 'none'")
                        page.locator(".guide-film button").click()
                        page.wait_for_function("""() => {
                            const v = document.querySelector('.showreel');
                            return v.controls && !v.paused && v.currentTime > 0;
                        }""", timeout=6000)
                        for route in ("index.html", "screenshots/index.html"):
                            check_route(page, f"http://127.0.0.1:{server.server_port}", lang, route)
                            assert not errors, errors
                    print(lang, "OK")
                browser.close()
        finally:
            server.shutdown()


if __name__ == "__main__":
    main()
