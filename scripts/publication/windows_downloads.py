"""Add Windows Direct Preview links to the Pages artifact, never to the feeds.

Publish the GitHub release first, then commit the signed windows-preview-{arch}.json
files to site/updates. The site uses the public release as its download catalogue.
Kat itself verifies the update signature with its pinned key.
"""
import base64
import functools
import hashlib
from http.client import HTTPException
import json
from pathlib import Path
import re
from urllib.error import HTTPError
from urllib.request import Request, urlopen

REPO = "etcusr/kat-translator"
RELEASES = f"https://github.com/{REPO}/releases"
MARKER = "<!-- windows-direct -->"


@functools.lru_cache(maxsize=2)
def release_for(tag):
    # Use the public API without credentials so a private draft cannot be listed.
    request = Request(f"https://api.github.com/repos/{REPO}/releases/tags/{tag}",
                      headers={"Accept": "application/vnd.github+json",
                               "User-Agent": "Kat-Pages"})
    try:
        with urlopen(request, timeout=12) as response:
            return json.load(response)
    except HTTPError as error:
        if error.code not in (403, 429) and error.code < 500:
            raise
        error.close()
        print(f"GitHub release API returned {error.code} for {tag}. Checking public files.")
    except (OSError, HTTPException) as error:
        print(f"Release lookup failed ({type(error).__name__}) for {tag}. Checking public files.")
    return None


def verify_public_file(url, size, expected):
    # This URL was built from the fixed repository and a validated version.
    # A draft is inaccessible anonymously. Never accept a redirect or HEAD alone.
    digest = hashlib.sha256()
    remaining = size
    with urlopen(Request(url, headers={"User-Agent": "Kat-Pages"}), timeout=20) as response:
        if response.status != 200 or not response.geturl().startswith("https://"):
            raise ValueError("Expected a complete HTTPS download")
        while remaining:
            chunk = response.read(min(1024 * 1024, remaining))
            if not chunk:
                raise ValueError("Incomplete installer")
            digest.update(chunk)
            remaining -= len(chunk)
        if response.read(1) or digest.hexdigest() != expected:
            raise ValueError("Installer size or digest mismatch")


def download(feed, arch, lookup):
    envelope = json.loads(feed.read_bytes())
    if set(envelope) != {"payload", "signature"} or len(base64.b64decode(envelope["signature"], validate=True)) != 64:
        raise ValueError(f"{arch}: invalid update envelope")
    data = json.loads(base64.b64decode(envelope["payload"], validate=True))
    identity = {"schema": 1, "platform": "windows-win32-preview", "channel": "preview",
                "architecture": arch, "package": "KatTranslator.DirectPreview",
                "publisher": "KatTranslator.DirectPreview"}
    if not isinstance(data, dict) or any(data.get(key) != value for key, value in identity.items()):
        raise ValueError(f"{arch}: expected a public Windows Direct Preview feed")

    version, build = data["version"], data["build"]
    minimum, size = data["minWindowsBuild"], data["size"]
    if not (re.fullmatch(r"[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}", version)
            and type(build) is int and 0 < build <= 65535
            and type(minimum) is int and 19041 <= minimum <= 2147483647
            and type(size) is int and 0 < size <= 2**31
            and re.fullmatch(r"[a-f0-9]{64}", data["sha256"])):
        raise ValueError(f"{arch}: invalid Windows release metadata")

    tag = f"windows-preview-v{version}-{build}"
    filename = f"kat-translator-{version}-{build}-{arch}-setup.exe"
    url = f"{RELEASES}/download/{tag}/{filename}"
    if data["url"] != url:
        raise ValueError(f"{arch}: unexpected installer address")
    release = lookup(tag)
    if release is None:
        verify_public_file(url, size, data["sha256"])
    elif release["draft"] or not release["published_at"] or release["tag_name"] != tag:
        raise ValueError(f"{arch}: {tag} has not been published")
    elif not any(asset["name"] == filename and asset["state"] == "uploaded"
               and asset["browser_download_url"] == url and asset["size"] == size
               and asset.get("digest") == "sha256:" + data["sha256"]
               for asset in release["assets"]):
        raise ValueError(f"{arch}: no matching public installer with the expected size and SHA-256")

    label = "ARM64" if arch == "arm64" else "x64"
    return (f'<a href="{url}"><span data-icon="windows"></span><strong>Windows · {label}</strong>'
            f'<small>{version} ({build}) · EXE · {size / 1_000_000:.0f} MB</small>'
            '<span data-icon="down"></span></a>\n'
            f'        <div><span><span data-word="windowsBuild">Windows build</span> {minimum}+</span> '
            f'<a href="{RELEASES}/tag/{tag}" class="under" '
            'data-word="verify">Release notes and SHA-256</a></div>')


def render(site, lookup=release_for):
    links = []
    for arch in ("x64", "arm64"):
        feed = site / "updates" / f"windows-preview-{arch}.json"
        if feed.is_file():
            try:
                links.append(download(feed, arch, lookup))
            except (OSError, HTTPException, ValueError, TypeError, KeyError) as error:
                # One missing or unverifiable asset must not block other releases.
                print(f"::warning::Omitting Windows {arch} download ({type(error).__name__})")
    if not links:
        return 0
    index = site / "index.html"
    html = index.read_text(encoding="utf-8")
    if html.count(MARKER) != 1:
        raise ValueError("Expected one Windows download slot")
    notice = ('<section id="windows"><h3>Windows Preview</h3><p data-word="windowsNote">'
              'This preview installer has no Windows code signature. Windows may show an unknown '
              'publisher warning or block installation.</p></section>')
    pending = index.with_name(".index.html.tmp")
    pending.write_text(html.replace(MARKER, "\n        ".join([notice, *links])), encoding="utf-8")
    pending.replace(index)
    return len(links)


if __name__ == "__main__":
    count = render(Path(__file__).resolve().parents[2] / "site")
    print(f"Windows Direct Preview installers included: {count}")
