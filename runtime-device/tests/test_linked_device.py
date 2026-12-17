import hashlib
import importlib.util
import json
from pathlib import Path
import plistlib
import struct
import tempfile

root = Path(__file__).resolve().parents[1]

def module(name):
    spec = importlib.util.spec_from_file_location(name, root / (name + ".py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m

inspect = module("inspect_linked_app")
restore = module("restore_device_sdk")
compile = module("compile_device_adapter")

def fails(fn):
    try:
        fn()
    except ValueError:
        return
    raise AssertionError("incorrectly accepted invalid device input")

def dylib(cmd, name):
    raw = name.encode() + b"\0"
    size = (24 + len(raw) + 7) // 8 * 8
    return struct.pack("<6I", cmd, size, 24, 0, 0, 0) + raw + bytes(size - 24 - len(raw))

def macho(kind, cpu=0x0100000c, platform=2, deps=(), ident=None, runpath=True):
    commands = [struct.pack("<6I", 0x32, 24, platform, 0, 0, 0)]
    if kind == 2 and runpath:
        raw=b"@executable_path/Frameworks\0"
        size=(12+len(raw)+7)//8*8
        commands.append(struct.pack("<3I",0x8000001c,size,12)+raw+bytes(size-12-len(raw)))
    if ident:
        commands.append(dylib(0xd, ident))
    commands += [dylib(0xc, name) for name in deps]
    data = b"".join(commands)
    return struct.pack("<8I", 0xfeedfacf, cpu, 0, kind, len(commands), len(data), 0, 0) + data

assert inspect.inspect_image(macho(6, ident=inspect.QEMU, deps=["/usr/lib/libSystem.B.dylib"]), 6)
assert inspect.inspect_image(macho(2, deps=[inspect.QEMU]), 2)
for payload, kind in [(macho(2, cpu=0x01000007, deps=[inspect.QEMU]),2),
                      (macho(6, platform=7, ident=inspect.QEMU),6),
                      (macho(2),2), (macho(2,deps=[inspect.QEMU],runpath=False),2), (macho(2, deps=[inspect.QEMU, "/opt/homebrew/lib/foo.dylib"]),2),
                      (macho(6, ident="@rpath/wrong"),6),
                      (macho(6, ident=inspect.QEMU, deps=[inspect.QEMU]),6), (b"bad",6)]:
    fails(lambda: inspect.inspect_image(payload, kind))

with tempfile.TemporaryDirectory() as d:
    d = Path(d)
    app = d / "AndroidRuntime.app"
    fw = app / "Frameworks/RuntimeQEMU.framework"
    fw.mkdir(parents=True)
    (fw / "Info.plist").write_bytes(plistlib.dumps(dict(CFBundlePackageType="FMWK",
        CFBundleExecutable="RuntimeQEMU", CFBundleSupportedPlatforms=["iPhoneOS"],
        CFBundleShortVersionString="0.0.48", CFBundleIdentifier="org.runtimelab.qemucore")))
    (fw / "RuntimeQEMU").write_bytes(macho(6, ident=inspect.QEMU))
    (app / "Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier="org.androidruntime.dev",
        CFBundleExecutable="AndroidRuntime", CFBundlePackageType="APPL", CFBundleSupportedPlatforms=["iPhoneOS"],
        UIDeviceFamily=[2], CFBundleShortVersionString="0.0.48", CFBundleVersion="48")))
    (app / "AndroidRuntime").write_bytes(macho(2, deps=[inspect.QEMU]))
    result = inspect.inspect_app(app)
    assert result["native_qemu_linked"] and not result["install_verified"]
    (fw / "RuntimeQEMU").write_bytes(macho(6, platform=7, ident=inspect.QEMU))
    fails(lambda: inspect.inspect_app(app))

    source = d / "artifact"
    source.mkdir()
    (source / "sdk.a").write_bytes(b"test")
    manifest = d / "manifest.json"
    manifest.write_text(json.dumps({"sdk.a":{"size":4,"sha256":hashlib.sha256(b"test").hexdigest()}}))
    restore.restore(source, d / "verified", manifest)
    assert (d / "verified/sdk.a").read_bytes() == b"test"
    (source / "sdk.a").write_bytes(b"bad!")
    fails(lambda: restore.restore(source, d / "bad", manifest))
    assert not (d / "bad").exists()
    (source / "sdk.a").unlink()
    (source / "sdk.a").symlink_to(d / "verified/sdk.a")
    fails(lambda: restore.restore(source, d / "bad", manifest))

    build=d/"qemu/build-ios"; build.mkdir(parents=True)
    cc=d/"ios-cc"
    bridge=build.parent/"system/runtime-bridge.c"
    adapter=d/"RuntimeQEMUAdapter.c"
    obj=d/"adapter.o"
    entry={"directory":str(build),"file":"../system/runtime-bridge.c","arguments":[str(cc),"-I.","-MD","-MQ",
        "bridge.o","-MF","bridge.d","-o","bridge.o","-c","../system/runtime-bridge.c"]}
    cwd, args = compile.adapter_command([entry],bridge,adapter,[d/"include"],obj,cc)
    assert cwd == build and str(adapter) in args and str(obj) in args
    assert "-MD" not in args and "bridge.d" not in args and "bridge.o" not in args
    assert "-I"+str(d/"include") in args
    fails(lambda: compile.adapter_command([entry,entry],bridge,adapter,[],obj,cc))
    fails(lambda: compile.adapter_command([entry],bridge,adapter,[],obj,d/"wrong-cc"))
print("PASS: linked-device Mach-O gate, wrong platform/dependency rejection, exact SDK verification, source-matched adapter compiler")
