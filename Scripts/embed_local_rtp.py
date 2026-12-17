"""Add locally installed RPG Maker assets to an unsigned personal Yume IPA."""
from argparse import ArgumentParser
from hashlib import sha256
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
import json
import plistlib

APP = "Payload/Yume.app/"
PREFIX = APP + "Runtimes/RTP/"
TYPES = {"Audio": {".mid", ".ogg", ".wav", ".mp3", ".m4a"},
         "Graphics": {".png", ".jpg", ".jpeg", ".bmp"},
         "Fonts": {".ttf", ".otf", ".ttc"}}


def collect(root, version):
    source = root / version
    if (source / "app").is_dir():
        source /= "app"
    files = {}
    for category, extensions in TYPES.items():
        directory = source / category
        if not directory.is_dir():
            if category == "Fonts":
                continue
            raise ValueError(f"Missing {directory}")
        for path in sorted(directory.rglob("*")):
            if not path.is_file() or path.is_symlink():
                continue
            if path.suffix.lower() not in extensions and not (
                category == "Fonts" and path.name.upper().startswith(("LICENSE", "README", "CHANGELOG"))
            ):
                continue
            if not path.resolve().is_relative_to(source.resolve()):
                raise ValueError(f"External file: {path}")
            files[PREFIX + version + "/" + path.relative_to(source).as_posix()] = path
        if not any(key.startswith(PREFIX + version + "/" + category + "/") for key in files):
            raise ValueError(f"Empty {directory}")
    return files


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("assets", type=Path, help="Local directory containing xp, vx and vx-ace")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    selected = {}
    for version in ("xp", "vx", "vx-ace"):
        files = collect(args.assets, version)
        print(version, len(files), "files,", sum(p.stat().st_size for p in files.values()), "bytes")
        selected.update(files)
    hashes = {}
    with ZipFile(args.ipa) as source:
        if any(n.startswith((APP + "_CodeSignature/", PREFIX)) for n in source.namelist()):
            raise ValueError("Expected an unsigned, unmodified Yume build")
        info = plistlib.loads(source.read(APP + "Info.plist"))
        if info["CFBundleExecutable"] != "Yume":
            raise ValueError("Unexpected app")
        with ZipFile(args.output, "x", compression=ZIP_DEFLATED, compresslevel=4) as dest:
            for entry in source.infolist():
                dest.writestr(entry, source.read(entry))
            for name, path in selected.items():
                data = path.read_bytes()
                hashes[name] = sha256(data).hexdigest()
                dest.writestr(name, data)
    with ZipFile(args.output) as check:
        if check.testzip() is not None:
            raise ValueError("IPA CRC failed")
        for name, digest in hashes.items():
            if sha256(check.read(name)).hexdigest() != digest:
                raise ValueError("Asset mismatch " + name)
        print(json.loads(check.read(APP + "YumeBuildInfo.json")))
    print("Verified", len(hashes), "assets. Personal use only. Sign before installing.")


if __name__ == "__main__":
    main()
