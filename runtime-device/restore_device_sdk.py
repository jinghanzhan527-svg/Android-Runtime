#!/usr/bin/env python3
"""Restore the exact device dependencies and QEMU patches, not the simulator dylib."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import shutil
import tempfile
import zipfile

MANIFEST = Path(__file__).with_name("device-sdk-v35-manifest.json")
ZIP_SHA = "97b4affc463bde4f0b9907b518582f85597f430fcb590a260120990b2bd0159c"

def sha(data):
    return hashlib.sha256(data).hexdigest()

def restore(source, dest, manifest_path=MANIFEST):
    source, dest = Path(source), Path(dest)
    entries = json.loads(Path(manifest_path).read_text())
    if dest.exists():
        raise ValueError("destination already exists")
    archive = None
    if source.is_file():
        if sha(source.read_bytes()) != ZIP_SHA:
            raise ValueError("backup ZIP digest mismatch")
        archive = zipfile.ZipFile(source)
    elif not source.is_dir():
        raise ValueError("missing artifact or backup ZIP")
    dest.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=".device-sdk-", dir=dest.parent))
    try:
        for name, expected in entries.items():
            relative = PurePosixPath(name)
            if relative.is_absolute() or ".." in relative.parts or not relative.parts:
                raise ValueError("unsafe manifest path")
            size = expected["size"]
            if not 0 <= size <= 32 * 1024 * 1024:
                raise ValueError("invalid manifest size")
            if archive:
                matches = [x for x in archive.infolist() if x.filename == name]
                if len(matches) != 1 or matches[0].file_size != size or matches[0].is_dir():
                    raise ValueError("missing/invalid ZIP member: " + name)
                data = archive.read(matches[0])
            else:
                p = source / relative
                if any((source / Path(*relative.parts[:i])).is_symlink()
                       for i in range(1, len(relative.parts) + 1)):
                    raise ValueError("symlink in artifact: " + name)
                if not p.is_file() or p.stat().st_size != size:
                    raise ValueError("missing/invalid artifact member: " + name)
                data = p.read_bytes()
            if len(data) != size or sha(data) != expected["sha256"]:
                raise ValueError("artifact digest mismatch: " + name)
            p = staging / relative
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(data)
        staging.rename(dest)
    finally:
        if archive:
            archive.close()
        if staging.exists():
            shutil.rmtree(staging)
    print(f"PASS: {len(entries)} exact v35 device SDK/source/patch files restored; no simulator framework copied")

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    restore(args.source, args.destination)
