#!/usr/bin/env python3
"""Fail closed if an Intel/simulator or incorrect native image is packaged."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import struct

QEMU = "@rpath/RuntimeQEMU.framework/RuntimeQEMU"

def inspect_image(data, kind):
    if len(data) < 32:
        raise ValueError("short Mach-O")
    magic, cpu, subtype, filetype, count, size, _, _ = struct.unpack_from("<8I", data)
    if (magic, cpu, filetype) != (0xfeedfacf, 0x0100000c, kind):
        raise ValueError("unexpected type or non-arm64 Mach-O")
    if count > 4096 or 32 + size > len(data):
        raise ValueError("invalid Mach-O commands")
    pos, platforms, deps, ids, rpaths = 32, [], [], [], []
    for _ in range(count):
        if pos + 8 > 32 + size:
            raise ValueError("truncated load command")
        cmd, n = struct.unpack_from("<II", data, pos)
        if n < 8 or n % 8 or pos + n > 32 + size:
            raise ValueError("invalid load command size")
        if cmd == 0x32:
            if n < 24:
                raise ValueError("short build command")
            platforms.append(struct.unpack_from("<I", data, pos + 8)[0])
        if cmd in (0xc, 0xd, 0x80000018, 0x8000001f, 0x20, 0x23, 0x80000023):
            if n < 24:
                raise ValueError("short dylib command")
            off = struct.unpack_from("<I", data, pos + 8)[0]
            if not 24 <= off < n:
                raise ValueError("invalid dylib offset")
            raw = data[pos + off:pos + n]
            if b"\0" not in raw:
                raise ValueError("unterminated dylib name")
            name = raw.split(b"\0", 1)[0].decode()
            if not name:
                raise ValueError("empty dependency")
            (ids if cmd == 0xd else deps).append(name)
        if cmd == 0x8000001c: # LC_RPATH
            if n < 16:
                raise ValueError("short rpath command")
            off = struct.unpack_from("<I", data, pos + 8)[0]
            if not 12 <= off < n or b"\0" not in data[pos + off:pos + n]:
                raise ValueError("invalid rpath")
            rpaths.append(data[pos + off:pos + n].split(b"\0", 1)[0].decode())
        pos += n
    if pos != 32 + size or platforms != [2]:
        raise ValueError("not the physical iOS device platform")
    if ids != ([QEMU] if kind == 6 else []):
        raise ValueError("invalid install name")
    for name in deps:
        if not name.startswith(("/usr/lib/", "/System/Library/Frameworks/")) and not (kind == 2 and name == QEMU):
            raise ValueError("unexpected host or bundled dependency: " + name)
    if kind == 2 and (deps.count(QEMU) != 1 or "@executable_path/Frameworks" not in rpaths):
        raise ValueError("App must link to one RuntimeQEMU framework with embedded-framework runpath")
    return {"architecture": "arm64", "platform": "iOS device",
            "sha256": hashlib.sha256(data).hexdigest(), "dependencies": deps, "runpaths": rpaths}

def inspect_framework(root):
    root = Path(root)
    info = plistlib.loads((root / "Info.plist").read_bytes())
    for key, value in dict(CFBundlePackageType="FMWK", CFBundleExecutable="RuntimeQEMU",
                           CFBundleSupportedPlatforms=["iPhoneOS"], CFBundleShortVersionString="0.0.48",
                           CFBundleIdentifier="org.runtimelab.qemucore").items():
        if info.get(key) != value:
            raise ValueError("invalid framework Info.plist: " + key)
    return inspect_image((root / "RuntimeQEMU").read_bytes(), 6)

def inspect_app(root):
    root = Path(root)
    info = plistlib.loads((root / "Info.plist").read_bytes())
    for key, value in dict(CFBundleIdentifier="org.androidruntime.dev", CFBundleExecutable="AndroidRuntime",
                           CFBundlePackageType="APPL", CFBundleSupportedPlatforms=["iPhoneOS"],
                           UIDeviceFamily=[2], CFBundleShortVersionString="0.0.48").items():
        if info.get(key) != value:
            raise ValueError("invalid App Info.plist: " + key)
    if str(info.get("CFBundleVersion")) != "48" or (root / "embedded.mobileprovision").exists():
        raise ValueError("incorrect build version or unexpected provisioning profile")
    app = inspect_image((root / "AndroidRuntime").read_bytes(), 2)
    framework = inspect_framework(root / "Frameworks/RuntimeQEMU.framework")
    return {"status": "unsigned-linked-device-build", "app": app, "framework": framework,
            "native_qemu_linked": True, "install_verified": False,
            "runtime_verified": False, "android_boot_verified": False}

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("path", type=Path)
    parser.add_argument("--framework", action="store_true")
    args = parser.parse_args()
    print(json.dumps(inspect_framework(args.path) if args.framework else inspect_app(args.path), indent=2))
