#!/usr/bin/env python3
"""Offline Windows-friendly preflight for Android Runtime's *unsigned* CI IPA.

Never signs, installs, executes, extracts a full archive or asks for credentials.
A passing result is structural evidence, not Apple signature or device validation.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import struct
import sys
import tempfile
import zipfile
import zlib

from package_device_ipa import INSPECTORS, MAX_BYTES, MAX_FILES, PREFIX

CHUNK = 1024 * 1024
MAX_REPORT = 64 * 1024
MAX_PLIST = 1024 * 1024
MAX_IMAGE = 128 * 1024 * 1024
MAX_CENTRAL = 16 * 1024 * 1024
MAX_ARCHIVE = MAX_BYTES + MAX_CENTRAL
HEX_SHA = re.compile(r"[0-9a-fA-F]{64}", re.ASCII)
WINDOWS_RESERVED = re.compile(r"(?i)(?:con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³])(?:\..*)?")
STAGED_LIMITS = {
    "Info.plist": MAX_PLIST,
    "AndroidRuntime": MAX_IMAGE,
    "Frameworks/RuntimeQEMU.framework/Info.plist": MAX_PLIST,
    "Frameworks/RuntimeQEMU.framework/RuntimeQEMU": MAX_IMAGE,
    "validation-exit.elf": MAX_IMAGE,
}


def _valid_sha(value):
    if not isinstance(value, str) or not HEX_SHA.fullmatch(value):
        raise ValueError("SHA-256 must contain exactly 64 hexadecimal digits")
    return value.lower()


def _report(path):
    path = Path(path)
    with path.open("rb") as f:
        raw = f.read(MAX_REPORT + 1)
    if len(raw) > MAX_REPORT:
        raise ValueError("CI report exceeds size limit")
    data = json.loads(raw)
    if not isinstance(data, dict):
        raise ValueError("CI report must be a JSON object")
    _valid_sha(data.get("ipa_sha256"))
    return data


def _member(info):
    name = info.filename
    if (name != info.orig_filename or not name.startswith(PREFIX)
            or info.is_dir() or info.flag_bits & 1):
        raise ValueError("invalid, encrypted or unexpected IPA member")
    rel = name[len(PREFIX):]
    parts = rel.split("/")
    for part in parts:
        if (not part or part in (".", "..") or part.endswith((" ", "."))
                or len(part) > 255 or WINDOWS_RESERVED.fullmatch(part)
                or any(ord(c) < 32 or ord(c) == 127 or c in '\\:<>|"?*' for c in part)):
            raise ValueError("unsafe Windows/archive member name")
    if any(p.casefold() == "_codesignature" or p.casefold().endswith(".mobileprovision") for p in parts):
        raise ValueError("signing material present; this preflight accepts only unsigned CI packages")
    if info.create_system != 3 or stat.S_IFMT(info.external_attr >> 16) != stat.S_IFREG:
        raise ValueError("expected regular Unix file member")
    if stat.S_IMODE(info.external_attr >> 16) not in (0o644, 0o755):
        raise ValueError("unexpected Unix file permissions")
    if info.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
        raise ValueError("unsupported compression method")
    return rel


def _central_directory(f, size):
    # This project writes a simple single-disk, no-comment, non-ZIP64 IPA.
    # Bound the directory before Python constructs ZipInfo objects.
    if size < 22:
        raise ValueError("missing ZIP end record")
    f.seek(-22, os.SEEK_END)
    signature, disk, cd_disk, disk_count, count, size_cd, offset_cd, comment = struct.unpack(
        "<4s4H2IH", f.read(22))
    if (signature != b"PK\x05\x06" or disk or cd_disk or disk_count != count or comment
            or not 0 < count <= MAX_FILES or not 46 <= size_cd <= MAX_CENTRAL
            or offset_cd + size_cd != size - 22):
        raise ValueError("invalid or oversized single-disk IPA ZIP directory")
    f.seek(0)
    return count


def _compare_report(report, result):
    for key in ("ipa_sha256", "ipa_bytes", "files", "app_version",
                "native_qemu_linked", "requires_development_signing"):
        if key not in report:
            raise ValueError("missing CI report field: " + key)
        actual = result[key]
        expected = report[key]
        if key == "ipa_sha256":
            expected = _valid_sha(expected)
        if type(actual) is not type(expected) or actual != expected:
            raise ValueError("CI report mismatch: " + key)


def verify(ipa, report_path=None, expected_sha=None):
    """Inspect bounded archive bytes and return a non-installability report."""
    ipa = Path(ipa)
    if ipa.suffix.lower() != ".ipa" or not ipa.is_file():
        raise ValueError("choose a regular .ipa file")
    report = _report(report_path) if report_path is not None else None
    expected_sha = _valid_sha(expected_sha) if expected_sha is not None else None
    with ipa.open("rb") as f:
        before = os.fstat(f.fileno())
        if not 0 < before.st_size <= MAX_ARCHIVE:
            raise ValueError("IPA archive outside size limit")
        sha = hashlib.sha256()
        for chunk in iter(lambda: f.read(CHUNK), b""):
            sha.update(chunk)
        digest = sha.hexdigest()
        if expected_sha is not None and digest != expected_sha:
            raise ValueError("IPA does not match the independently supplied SHA-256")
        if report is not None and digest != _valid_sha(report["ipa_sha256"]):
            raise ValueError("IPA does not match the CI report SHA-256")
        expected_count = _central_directory(f, before.st_size)
        with zipfile.ZipFile(f) as z, tempfile.TemporaryDirectory(prefix="runtime-ipa-check-") as tmp:
            root = Path(tmp) / "AndroidRuntime.app"
            root.mkdir()
            entries = z.infolist()
            if len(entries) != expected_count:
                raise ValueError("IPA file count outside limit")
            seen = set()
            prefixes = {}
            members = {}
            total = 0
            for info in entries:
                rel = _member(info)
                folded = rel.casefold()
                if folded in seen:
                    raise ValueError("duplicate or case-colliding archive member")
                seen.add(folded)
                parts = rel.split("/")
                for i in range(1, len(parts) + 1):
                    prefix = "/".join(parts[:i])
                    key = prefix.casefold()
                    if prefixes.setdefault(key, prefix) != prefix:
                        raise ValueError("case-colliding archive path component")
                total += info.file_size
                if info.file_size < 0 or total > MAX_BYTES:
                    raise ValueError("IPA expanded size outside limit")
                if rel in STAGED_LIMITS and info.file_size > STAGED_LIMITS[rel]:
                    raise ValueError("oversized inspection file: " + rel)
                members[rel] = info
            for rel in members:
                parts = rel.split("/")
                if any("/".join(parts[:i]).casefold() in seen for i in range(1, len(parts))):
                    raise ValueError("file/directory archive collision")
            for needed in ("Info.plist", "AndroidRuntime"):
                if needed not in members:
                    raise ValueError("missing required member: " + needed)
            # Stream every entry for CRC verification; only fixed, needed
            # inspection paths are copied into a private temporary directory.
            for rel, info in members.items():
                target = root.joinpath(*rel.split("/")) if rel in STAGED_LIMITS else None
                if target is not None:
                    target.parent.mkdir(parents=True, exist_ok=True)
                with z.open(info) as source:
                    count = 0
                    dest = target.open("xb") if target is not None else None
                    try:
                        for chunk in iter(lambda: source.read(CHUNK), b""):
                            count += len(chunk)
                            if count > info.file_size:
                                raise ValueError("archive expanded beyond advertised size")
                            if dest:
                                dest.write(chunk)
                        if count != info.file_size:
                            raise ValueError("archive member size mismatch")
                    finally:
                        if dest:
                            dest.close()
            metadata = plistlib.loads((root / "Info.plist").read_bytes())
            version = metadata.get("CFBundleShortVersionString")
            if not isinstance(version, str) or version not in INSPECTORS:
                raise ValueError("unsupported compiled Android Runtime version")
            required_exec = ["AndroidRuntime"]
            if version != "0.0.47":
                required_exec.append("Frameworks/RuntimeQEMU.framework/RuntimeQEMU")
            for name in required_exec:
                if name not in members or stat.S_IMODE(members[name].external_attr >> 16) != 0o755:
                    raise ValueError("missing executable or permission: " + name)
            if version == "0.0.47" and any("runtimeqemu" in part.casefold() for rel in members for part in rel.split("/")):
                raise ValueError("unexpected Framework in shell-only build")
            inspected = INSPECTORS[version](root)
        after = os.fstat(f.fileno())
        if (after.st_size, after.st_mtime_ns) != (before.st_size, before.st_mtime_ns):
            raise ValueError("IPA changed during inspection")
    result = {
        "tool_version": "0.0.51",
        "status": "unsigned-ipa-structure-verified",
        "app_version": version,
        "bundle_identifier": "org.androidruntime.dev",
        "architecture": "arm64",
        "platform": "iOS device (iPad)",
        "ipa_sha256": digest,
        "ipa_bytes": before.st_size,
        "files": len(entries),
        "native_qemu_linked": inspected["native_qemu_linked"],
        "self_test_guest_present": version == "0.0.49",
        "ci_report_matched": report is not None,
        "expected_sha256_matched": expected_sha is not None,
        "origin_authenticated": False,
        "requires_development_signing": True,
        "signature_verified": False,
        "install_verified": False,
        "runtime_verified": False,
        "android_boot_verified": False,
    }
    if report is not None:
        _compare_report(report, result)
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--report", type=Path, help="trusted CI ipa-report.json")
    parser.add_argument("--sha256", help="expected SHA-256 from a separately trusted source")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)
    try:
        out = verify(args.ipa, args.report, args.sha256)
    except (OSError, ValueError, TypeError, AttributeError, KeyError, EOFError, RuntimeError, zipfile.BadZipFile, plistlib.InvalidFileException, struct.error, zlib.error) as e:
        if args.json:
            print(json.dumps({"status": "rejected", "error": str(e), "install_verified": False}))
        else:
            print("FAIL: " + str(e), file=sys.stderr)
        return 2
    if args.json:
        print(json.dumps(out, indent=2))
    else:
        print("PASS: unsigned iPad IPA structure verified")
        print("App version:", out["app_version"], "| Native QEMU:", out["native_qemu_linked"])
        print("SHA-256:", out["ipa_sha256"])
        print("CI report matched:", out["ci_report_matched"], "| Expected SHA-256 matched:", out["expected_sha256_matched"])
        print("IMPORTANT: not signature-verified, not installed, not runtime-tested.")
        print("Use only an authorized Apple development signing and device installation workflow.")
        if not out["ci_report_matched"] and not out["expected_sha256_matched"]:
            print("WARNING: compare this SHA-256 with your trusted build report before signing.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
