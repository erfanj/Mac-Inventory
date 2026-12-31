#!/usr/bin/env python3
"""Measures what the most popular Mac apps are made of, for the page in site/inside.

usage: Scripts/weigh-apps.py <work folder> [app ...]

Takes the 100 apps that were installed most often through Homebrew in the past 30 days, downloads each one from its maker,
and adds up the files inside without running any of them. Needs 7zz (7-Zip 26 or later) and about 20 GB of free space.
What was measured stays in the work folder, so that a second run only repeats what's missing.
"""

import concurrent.futures
import datetime
import hashlib
import json
import lzma
import os
import re
import shutil
import struct
import subprocess
import sys
import urllib.request
from collections import Counter
from pathlib import Path

HOW_MANY = 100
OUTPUT = Path(__file__).resolve().parent.parent / "site/inside/apps.json"

# Homebrew installs these from a package, so its list doesn't say that they're apps.
FROM_PACKAGES = {"microsoft-teams", "zoom", "google-drive"}
BROWSERS = {"google-chrome", "microsoft-edge", "brave-browser", "ungoogled-chromium", "firefox", "zen"}
LEFT_OUT = {
    "discord": "Its download is only an installer.",
    "orbstack": "Part of its disk image couldn't be read.",
}
# WeChat has Chromium in it too, but mixed with code of its own, so there's no telling how much of it is the browser.
MIXED = {"wechat"}
NAMES = {
    "visual-studio-code": "Visual Studio Code", "wechat": "WeChat", "telegram": "Telegram", "drawio": "draw.io",
    "intellij-idea": "IntelliJ IDEA", "hermes-desktop": "Hermes Agent", "pgadmin4": "pgAdmin 4", "firefox": "Firefox",
    "antigravity": "Antigravity", "zoom": "Zoom", "zen": "Zen", "dbeaver-community": "DBeaver", "alt-tab": "AltTab",
}

# What a tile can be. The page has the colours, in the same order.
ENGINE, INTEL, LANGUAGES, CODE, OTHER = range(5)

# Only Chromium has these files, whatever the framework around it is called.
CHROMIUM_FILES = {"icudtl.dat", "v8_context_snapshot.arm64.bin", "qtwebengine_resources.pak"}
LANGUAGE = re.compile(r"/([^/]+)\.lproj/")
ENGLISH = re.compile(r"en([_-]\w+)?|English|Base")


def fetch_json(address):
    with urllib.request.urlopen(address) as response:
        return json.load(response)


def popular_apps():
    casks = {cask["token"]: cask for cask in fetch_json("https://formulae.brew.sh/api/cask.json")}
    apps = []
    for item in fetch_json("https://formulae.brew.sh/api/analytics/cask-install/30d.json")["items"]:
        cask = casks.get(item["cask"])
        if not cask or "@" in cask["token"]:
            continue
        bundles = [name for artifact in cask["artifacts"] for name in artifact.get("app") or [] if isinstance(name, str)]
        if bundles or cask["token"] in FROM_PACKAGES:
            apps.append({
                "token": cask["token"], "name": cask["name"][0], "version": cask["version"].split(",")[0],
                "url": cask["url"], "sha256": cask["sha256"], "bundle": os.path.basename(bundles[0]) if bundles else None,
            })
        if len(apps) == HOW_MANY:
            break
    return apps


def processors(path, size):
    """How many bytes of a program are for Intel and for other processors. None if it isn't a program."""
    with open(path, "rb") as file:
        header = file.read(4096)
    if len(header) < 32:
        return None
    magic, count = struct.unpack(">II", header[:8])
    if magic in (0xCAFEBABE, 0xCAFEBABF) and 0 < count < 8:
        entry = ">5I" if magic == 0xCAFEBABE else ">IIQQII"
        slices = [struct.unpack_from(entry, header, 8 + index * struct.calcsize(entry)) for index in range(count)]
        if any(part[0] & 0xFFFFFF not in (7, 12) for part in slices):
            return None  # Java's class files begin with the same number.
        intel = sum(part[3] for part in slices if part[0] & 0xFFFFFF == 7)
        return intel, size - intel
    magic, processor = struct.unpack("<II", header[:8])
    if magic in (0xFEEDFACE, 0xFEEDFACF):
        return (size, 0) if processor & 0xFFFFFF == 7 else (0, size)
    return None


def find_apps(folder):
    found = []
    for parent, folders, _ in os.walk(folder):
        for name in [name for name in folders if name.endswith(".app")]:
            folders.remove(name)
            if not os.path.islink(os.path.join(parent, name)):
                found.append(os.path.join(parent, name))
    return found


def unpack(archive, folder, depth=0):
    """Unpacks an archive and, as long as there's no app, the archives inside of it."""
    result = subprocess.run(["7zz", "x", "-y", "-bd", "-snl", f"-o{folder}", archive], capture_output=True, text=True,
                            errors="replace", stdin=subprocess.DEVNULL)
    # 7-Zip leaves out links that lead elsewhere. They have no size, so nothing is missing.
    problems = [line for line in result.stdout.splitlines() if line.startswith("ERROR") and "link" not in line]
    if find_apps(folder) or depth > 4:
        return problems
    for parent, _, names in list(os.walk(folder)):
        for name in names:
            inner = os.path.join(parent, name)
            if os.path.islink(inner) or not (name.startswith("Payload") or name.endswith((".pkg", ".dmg", ".cpio"))):
                continue
            with open(inner, "rb") as file:
                if file.read(4) == b"pbzx":
                    file.read(8)
                    with open(inner + ".cpio", "wb") as output:
                        while len(header := file.read(16)) == 16:
                            data = file.read(struct.unpack(">QQ", header)[1])
                            output.write(lzma.decompress(data) if data.startswith(b"\xfd7zXZ") else data)
                    inner += ".cpio"
            problems += unpack(inner, inner + ".contents", depth + 1)
    return problems


def list_files(app):
    """Every file as [path, size], and for programs also how much of it is for Intel."""
    files, seen = [], set()
    for parent, _, names in os.walk(app):
        for name in names:
            path = os.path.join(parent, name)
            status = os.lstat(path)
            # 7-Zip writes some attributes as files with a colon in their name.
            if os.path.islink(path) or status.st_ino in seen or re.search(r":(com\.apple|rsrc)", name):
                continue
            seen.add(status.st_ino)
            parts = processors(path, status.st_size)
            files.append([os.path.relpath(path, app), status.st_size] + ([parts[0]] if parts else []))
    return files


def weigh(app, work):
    result = work / f"{app['token']}.json"
    if result.exists():
        return
    download, folder = work / f"{app['token']}.download", work / f"{app['token']}.contents"
    try:
        command = ["curl", "-sSfL", "--retry", "2", "-o", download, app["url"]]
        # A few makers only answer browsers.
        if subprocess.run(command, stderr=subprocess.DEVNULL).returncode:
            subprocess.run([*command, "-A", "Mozilla/5.0 (Macintosh)"], check=True)
        if app["sha256"] != "no_check":
            with open(download, "rb") as file:
                if hashlib.file_digest(file, "sha256").hexdigest() != app["sha256"]:
                    raise ValueError("the checksum is wrong")
        if problems := unpack(str(download), str(folder)):
            raise ValueError(problems[0])
        apps = find_apps(folder)
        apps = [path for path in apps if os.path.basename(path) == app["bundle"]] or apps
        if not apps:
            raise ValueError("there's no app in it")
        files = max((list_files(path) for path in apps), key=lambda files: sum(file[1] for file in files))
        result.write_text(json.dumps({**app, "files": files}))
    finally:
        shutil.rmtree(folder, ignore_errors=True)
        download.unlink(missing_ok=True)


def summarize(app):
    """What the page needs to know: the browser engine by itself, and the rest of the app with its largest files."""
    engines = set()
    for path, *_ in app["files"]:
        framework = re.match(r"(.*?[^/]+\.framework)/", path)
        if framework and os.path.basename(path) in CHROMIUM_FILES and "Flutter" not in framework[1]:
            engines.add(framework[1] + "/")
    if app["token"] in MIXED:
        engines.clear()

    engine, own, largest = Counter(), Counter(), Counter()
    for path, size, *intel in app["files"]:
        is_engine = path.startswith(tuple(engines))
        parts = engine if is_engine else own
        if intel:
            parts[INTEL] += intel[0]
            size -= intel[0]
        language = LANGUAGE.search(path)
        if language and not ENGLISH.fullmatch(language[1]):
            parts[LANGUAGES] += size
        elif is_engine:
            parts[ENGINE] += size
        else:
            largest[path, CODE if intel else OTHER] += size

    total = sum(file[1] for file in app["files"])
    tiles = [[os.path.basename(path), size, kind] for (path, kind), size in largest.most_common(14)
             if size >= max(1e6, total * 0.006)]
    rest = sum(largest.values()) - sum(size for _, size, _ in tiles)
    tiles += [["Code for Intel Macs", own[INTEL], INTEL], ["Translations", own[LANGUAGES], LANGUAGES], ["Everything else", rest, OTHER]]
    summary = {"id": app["token"], "name": NAMES.get(app["token"], app["name"]), "version": app["version"], "size": total,
               "files": len(app["files"]), "own": [tile for tile in tiles if tile[1]]}
    if engines:
        tiles = [["Chromium", engine[ENGINE], ENGINE], ["Code for Intel Macs", engine[INTEL], INTEL],
                 ["Translations", engine[LANGUAGES], LANGUAGES]]
        summary["engine"] = [tile for tile in tiles if tile[1]]
    if app["token"] in BROWSERS:
        summary["isBrowser"] = True
    return summary


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    work, wanted = Path(sys.argv[1]), sys.argv[2:]
    work.mkdir(parents=True, exist_ok=True)
    # The list changes every day, so it's kept together with what was measured.
    chosen = work / "apps.list"
    if not chosen.exists():
        chosen.write_text(json.dumps({"date": datetime.date.today().isoformat(), "apps": popular_apps()}, indent=1))
    listed = json.loads(chosen.read_text())

    left_out = dict(LEFT_OUT)
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        apps = [app for app in listed["apps"] if app["token"] not in LEFT_OUT and (not wanted or app["token"] in wanted)]
        for app, job in [(app, pool.submit(weigh, app, work)) for app in apps]:
            try:
                job.result()
            except Exception as error:
                print(f"{app['name']}: {error}", file=sys.stderr)
                left_out[app["token"]] = "It couldn't be downloaded or unpacked."
    if wanted:
        return

    names = {app["token"]: app["name"] for app in listed["apps"]}
    measured = [summarize(json.loads((work / f"{app['token']}.json").read_text())) for app in apps if app["token"] not in left_out]
    # One app per line, so that changes are easy to see.
    lines = ",\n".join(json.dumps(app, ensure_ascii=False, separators=(",", ":")) for app in measured)
    reasons = json.dumps([[names[token], reason] for token, reason in left_out.items() if token in names], ensure_ascii=False)
    OUTPUT.write_text(f'{{"date":"{listed["date"]}","leftOut":{reasons},"apps":[\n{lines}\n]}}\n')
    print(f"{len(measured)} apps, {sum(app['size'] for app in measured) / 1e9:.1f} GB")


if __name__ == "__main__":
    main()
