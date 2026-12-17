"""Portable tests for v51 Windows preflight; all Mach-O fixtures are synthetic."""
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import plistlib
import stat
import struct
import subprocess
import sys
import tempfile
import unittest
import warnings
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from package_device_ipa import package, PREFIX
from inspect_linked_app import QEMU
from prepare_device_project import GUEST_SHA
from verify_device_ipa import verify


def macho(kind, platform=2, linked=True):
    def command(code, name):
        b = name.encode() + b"\0"
        n = (24 + len(b) + 7) // 8 * 8
        return struct.pack("<6I", code, n, 24, 0, 0, 0) + b + bytes(n - 24 - len(b))
    cs = [struct.pack("<6I", 0x32, 24, platform, 0, 0, 0)]
    if kind == 6:
        cs.append(command(0xd, QEMU))
    if kind == 2 and linked:
        cs.append(command(0xc, QEMU))
        s = b"@executable_path/Frameworks\0"
        n = (12 + len(s) + 7) // 8 * 8
        cs.append(struct.pack("<3I", 0x8000001c, n, 12) + s + bytes(n - 12 - len(s)))
    data = b"".join(cs)
    return struct.pack("<8I", 0xfeedfacf, 0x0100000c, 0, kind, len(cs), len(data), 0, 0) + data


def fixture(temp, version):
    folder = temp / version
    folder.mkdir()
    app = folder / "AndroidRuntime.app"
    app.mkdir()
    (app / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": "org.androidruntime.dev", "CFBundleExecutable": "AndroidRuntime",
        "CFBundlePackageType": "APPL", "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "UIDeviceFamily": [2], "CFBundleShortVersionString": version,
        "CFBundleVersion": version.split(".")[-1],
    }))
    exe = app / "AndroidRuntime"
    exe.write_bytes(macho(2, linked=version != "0.0.47"))
    exe.chmod(0o755)
    if version != "0.0.47":
        fw = app / "Frameworks" / "RuntimeQEMU.framework"
        fw.mkdir(parents=True)
        (fw / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundlePackageType": "FMWK", "CFBundleExecutable": "RuntimeQEMU",
            "CFBundleSupportedPlatforms": ["iPhoneOS"], "CFBundleShortVersionString": "0.0.48",
            "CFBundleIdentifier": "org.runtimelab.qemucore",
        }))
        (fw / "RuntimeQEMU").write_bytes(macho(6))
        (fw / "RuntimeQEMU").chmod(0o755)
    if version == "0.0.49":
        spec = importlib.util.spec_from_file_location("guests", ROOT.parent / "runtime-validation" / "make_guests.py")
        guests = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(guests)
        elf = guests.guest(False)
        assert hashlib.sha256(elf).hexdigest() == GUEST_SHA
        (app / "validation-exit.elf").write_bytes(elf)
    ipa = folder / "unsigned.ipa"
    report = package(app, ipa, version)
    path = folder / "ipa-report.json"
    path.write_text(json.dumps(report))
    return ipa, path, report


def entry(rel, content=b"x", mode=stat.S_IFREG | 0o644):
    info = zipfile.ZipInfo(PREFIX + rel)
    info.create_system = 3
    info.external_attr = mode << 16
    info.compress_type = zipfile.ZIP_STORED
    return info, content


class PreflightTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix="test ipa with spaces ")
        cls.root = Path(cls.tmp.name)
        cls.fixtures = {v: fixture(cls.root, v) for v in ("0.0.47", "0.0.48", "0.0.49")}
        cls.ipa, cls.report, cls.report_data = cls.fixtures["0.0.49"]

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def changed(self, name, transform):
        destination = self.root / (name + ".ipa")
        with zipfile.ZipFile(self.ipa) as z:
            entries = [(copy.copy(info), z.read(info)) for info in z.infolist()]
        with warnings.catch_warnings(), zipfile.ZipFile(destination, "w") as z:
            warnings.simplefilter("ignore", UserWarning)
            for info, content in transform(entries):
                z.writestr(info, content)
        return destination

    def reject(self, path):
        with self.assertRaises((ValueError, OSError, zipfile.BadZipFile)):
            verify(path)

    def test_three_versions_and_no_install_claim(self):
        for version, (ipa, report, data) in self.fixtures.items():
            with self.subTest(version=version):
                out = verify(ipa, report, data["ipa_sha256"].upper())
                self.assertEqual(out["app_version"], version)
                self.assertEqual(out["native_qemu_linked"], version != "0.0.47")
                self.assertEqual(out["self_test_guest_present"], version == "0.0.49")
                self.assertTrue(out["ci_report_matched"] and out["expected_sha256_matched"])
                for flag in ("origin_authenticated", "signature_verified", "install_verified", "runtime_verified", "android_boot_verified"):
                    self.assertFalse(out[flag])

    def test_no_report_does_not_prove_origin(self):
        out = verify(self.ipa)
        self.assertFalse(out["ci_report_matched"] or out["origin_authenticated"])

    def test_bad_expected_sha(self):
        for value in ("0" * 64, "not-a-hash"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                verify(self.ipa, expected_sha=value)

    def test_ci_report_mismatch(self):
        for field, value in (("ipa_sha256", "0"*64), ("files", 999),
                             ("app_version", "0.0.48"), ("native_qemu_linked", 1),
                             ("requires_development_signing", False)):
            with self.subTest(field=field):
                bad = self.root / ("wrong-" + field + ".json")
                bad.write_text(json.dumps({**self.report_data, field:value}))
                with self.assertRaises(ValueError):
                    verify(self.ipa, bad)

    def test_unsafe_paths_and_signing_material(self):
        for i, rel in enumerate(("../evil", "a/../../evil", "/abs", "a\\b", "a:stream",
                                 "NUL.txt", "folder/COM1", "name.", "name ", "A//B",
                                 "_CodeSignature/CodeResources", "embedded.mobileprovision")):
            with self.subTest(rel=rel):
                self.reject(self.changed("unsafe"+str(i), lambda e: e+[entry(rel)]))

    def test_case_duplicate_parent_and_file_directory_collision(self):
        for i, additions in enumerate((
            [entry("Info.plist")], [entry("info.plist")],
            [entry("A/a"), entry("a/b")], [entry("A"), entry("A/B")],
        )):
            with self.subTest(case=i):
                self.reject(self.changed("collision"+str(i), lambda e:e+additions))

    def test_symlink_regular_mode_requirement(self):
        self.reject(self.changed("symlink", lambda e:e+[entry("symlink", b"outside", stat.S_IFLNK|0o777)]))
        self.reject(self.changed("badperm", lambda e:e+[entry("badperm", b"data", stat.S_IFREG|0o777)]))

    def test_missing_framework_and_guest(self):
        for rel in ("Frameworks/RuntimeQEMU.framework/RuntimeQEMU", "validation-exit.elf"):
            with self.subTest(rel=rel):
                self.reject(self.changed("missing"+rel.split("/")[-1], lambda e:[
                    (i,d) for i,d in e if i.filename != PREFIX+rel]))

    def test_bad_guest_and_simulator(self):
        for rel, data in (("validation-exit.elf", b"wrong"), ("AndroidRuntime", macho(2, platform=7))):
            with self.subTest(rel=rel):
                self.reject(self.changed("bad"+rel, lambda e:[
                    (i, data if i.filename == PREFIX+rel else d) for i,d in e]))

    def test_missing_executable_permission(self):
        def transform(entries):
            for info, data in entries:
                if info.filename == PREFIX + "AndroidRuntime":
                    info.external_attr = (stat.S_IFREG | 0o644) << 16
                yield info, data
        self.reject(self.changed("not-executable", transform))

    def test_corrupted_crc_and_trailing_bytes(self):
        marker = b"uncompressed CRC marker 0123456789"
        bad = self.changed("crc", lambda e:e+[entry("resource", marker)])
        raw = bad.read_bytes()
        self.assertEqual(raw.count(marker), 1)
        bad.write_bytes(raw.replace(marker, b"X" + marker[1:], 1))
        self.reject(bad)
        trailing = self.root / "trailing.ipa"
        trailing.write_bytes(self.ipa.read_bytes() + b"trailing")
        self.reject(trailing)

    def test_cli_json_and_exit_code(self):
        cmd = [sys.executable, str(ROOT/"verify_device_ipa.py"), str(self.ipa), "--json"]
        good = subprocess.run(cmd+["--report",str(self.report)], capture_output=True, text=True)
        self.assertEqual(good.returncode, 0, good.stderr)
        self.assertFalse(json.loads(good.stdout)["install_verified"])
        bad = subprocess.run(cmd+["--sha256","0"*64], capture_output=True, text=True)
        self.assertEqual(bad.returncode, 2)
        self.assertEqual(json.loads(bad.stdout)["status"], "rejected")


if __name__ == "__main__":
    unittest.main(verbosity=2)
