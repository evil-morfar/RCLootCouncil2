#!/usr/bin/env python3
"""Build a standalone WoW Forever bundle from the current source tree."""

import os
import re
import tempfile
from pathlib import Path
from xml.etree import ElementTree
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "dist" / "NOFAME-Loot-Council-Forever.zip"
TOC = Path("RCLootCouncil.toc")
RUNTIME_DIRS = {"Classes", "Core", "Forever", "Libs", "Locale", "Modules", "Patches", "UI", "Utils"}
MEDIA_TYPES = {".blp", ".dds", ".tga", ".ogg", ".mp3", ".wav", ".ttf", ".otf"}
OLD_MEDIA = {Path("Media/logo.tga"), Path("Media/rc_banner.tga")}
SYNC_FILES = ("sync.bat", "wcl_sync.py", "guild_data.py", ".env.example")


def read(path):
    resolved = (ROOT / path).resolve()
    if ROOT not in resolved.parents:
        raise ValueError(f"Package input is outside the repository: {path}")
    return resolved.read_bytes()


def forever_toc(toc):
    prefix = b"## Interface-Forever:"
    interface = next((line[len(prefix):].strip() for line in toc.splitlines() if line.startswith(prefix)), None)
    if not interface:
        raise ValueError(f"{TOC} is missing the Forever interface number")
    toc, replaced = re.subn(rb"(?m)^## Interface:[^\r\n]*", b"## Interface: " + interface, toc, count=1)
    if not replaced:
        raise ValueError(f"{TOC} is missing the main interface header")
    return re.sub(rb"(?m)^## Interface-Forever:[^\r\n]*\r?\n", b"", toc, count=1)


def addon_files():
    files = {TOC: forever_toc(read(TOC)), Path("LICENSE.md"): read(Path("LICENSE.md"))}

    def add_reference(relative):
        if relative in files:
            return
        if relative not in (Path("core.lua"), Path("ml_core.lua"), Path("embeds.xml")):
            if (relative.parts[0] not in RUNTIME_DIRS or relative.suffix not in {".lua", ".xml"}
                    or any(part.startswith(".") for part in relative.parts)):
                raise ValueError(f"Unexpected addon reference: {relative}")
        data = read(relative)
        if relative.suffix == ".lua":
            data = re.sub(rb"(?ms)^[ \t]*--@debug@\r?\n.*?^[ \t]*--@end-debug@[^\r\n]*\r?\n", b"", data)
        files[relative] = data
        if relative.suffix == ".xml":
            for node in ElementTree.fromstring(data).iter():
                name = node.get("file")
                if name and node.tag.rsplit("}", 1)[-1] in {"Include", "Script"}:
                    add_reference(relative.parent / Path(name.replace("\\", "/")))

    for line in files[TOC].decode("utf-8-sig").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            relative = line.split(" [", 1)[0].strip().replace("\\", "/")
            add_reference(Path(relative))
    for file in sorted((ROOT / "Media").rglob("*")):
        relative = file.relative_to(ROOT)
        if (file.is_file() and file.suffix.lower() in MEDIA_TYPES and relative not in OLD_MEDIA
                and all(not part.startswith(".") for part in relative.parts)):
            files[relative] = read(relative)
    for file in sorted((ROOT / "Libs").rglob("LICENSE*")):
        if file.is_file():
            relative = file.relative_to(ROOT)
            files[relative] = read(relative)
    return files


def build():
    files = addon_files()
    guide = read(Path("README.md")).decode("utf-8")
    quickstart = guide.split("## Para preparar el ZIP", 1)[0].rstrip() + "\n"
    OUT.parent.mkdir(exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=OUT.parent, suffix=".tmp", delete=False) as handle:
        build_path = Path(handle.name)
    try:
        with ZipFile(build_path, "w", ZIP_DEFLATED) as archive:
            archive.writestr("README.md", quickstart)
            for path, data in files.items():
                archive.writestr("RCLootCouncil/" + path.as_posix(), data)
            for name in SYNC_FILES:
                relative = Path("tools/wcl_sync") / name
                archive.writestr(relative.as_posix(), read(relative))
        os.replace(build_path, OUT)
    finally:
        build_path.unlink(missing_ok=True)
    print(f"Built {OUT}")


if __name__ == "__main__":
    build()
