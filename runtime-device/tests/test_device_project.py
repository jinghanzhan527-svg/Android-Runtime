"""Synthetic ARM64 Mach-O fixtures only; no Apple SDK or real signing."""
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import struct
import sys
import tempfile
import xml.etree.ElementTree as ET
import zipfile

root=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root))
from prepare_device_project import generate,read_kit,project_text,REV,FW,GUEST_SHA
from inspect_development_app import inspect_development_app
from inspect_linked_app import QEMU

def macho(kind,platform=2):
    def cmd_dylib(code,name):
        data=name.encode()+b"\0";size=(24+len(data)+7)//8*8
        return struct.pack("<6I",code,size,24,0,0,0)+data+bytes(size-24-len(data))
    commands=[struct.pack("<6I",0x32,24,platform,0,0,0)]
    if kind==6:commands.append(cmd_dylib(0xd,QEMU))
    if kind==2:
        commands.append(cmd_dylib(0xc,QEMU))
        raw=b"@executable_path/Frameworks\0";size=(12+len(raw)+7)//8*8
        commands.append(struct.pack("<3I",0x8000001c,size,12)+raw+bytes(size-12-len(raw)))
    data=b"".join(commands)
    return struct.pack("<8I",0xfeedfacf,0x0100000c,0,kind,len(commands),len(data),0,0)+data

def sha(data):return hashlib.sha256(data).hexdigest()
def fails(fn):
    try:fn()
    except (ValueError,FileNotFoundError):return
    raise AssertionError("accepted invalid device input")

with tempfile.TemporaryDirectory() as d:
    d=Path(d)
    repo=d/"repo with spaces";app=repo/"runtime-app"
    app.mkdir(parents=True)
    shutil.copytree(root.parent/"runtime-app/AndroidRuntime.xcodeproj",app/"AndroidRuntime.xcodeproj")
    (repo/"runtime-validation").mkdir()
    shutil.copy(root.parent/"runtime-validation/make_guests.py",repo/"runtime-validation/make_guests.py")
    base=(app/"AndroidRuntime.xcodeproj/project.pbxproj").read_bytes()
    fw=macho(6);adapter=macho(1)
    files={
        FW+"RuntimeQEMU":fw, FW+"Info.plist":plistlib.dumps(dict(CFBundlePackageType="FMWK",
        CFBundleExecutable="RuntimeQEMU",CFBundleSupportedPlatforms=["iPhoneOS"],CFBundleShortVersionString="0.0.48",
        CFBundleIdentifier="org.runtimelab.qemucore")),
        FW+"Headers/RuntimeQEMU.h":b"/* synthetic */",FW+"Modules/module.modulemap":b"/* synthetic */",
        "adapter.o":adapter, "qemu-revision.txt":(REV+"\n").encode(),
        "SHA256SUMS":f"{sha(fw)}  {FW}RuntimeQEMU\n{sha(adapter)}  adapter.o\n".encode(),
        "framework-report.json":json.dumps(dict(sha256=sha(fw),architecture="arm64",platform="iOS device")).encode()}
    def zip_kit(path,values):
        with zipfile.ZipFile(path,"w") as z:
            for k,v in values.items():z.writestr("link-kit/"+k,v)
    kit=d/"kit.zip"
    zip_kit(kit,files)
    generate(repo,kit)
    assert (app/"AndroidRuntime.xcodeproj/project.pbxproj").read_bytes()==base
    dev=app/"AndroidRuntimeDevice.xcodeproj"
    s=(dev/"project.pbxproj").read_text()
    ids=re.findall(r"^\s*(A[0-9A-F]{23})\s*=\s*\{",s,re.M)
    assert len(ids)==len(set(ids)) and set(ids)==set(re.findall(r"\bA[0-9A-F]{23}\b",s))
    assert s.count("CodeSignOnCopy")==1 and "dstSubfolderSpec = 10" in s
    assert "iphonesimulator" not in s and "DEVELOPMENT_TEAM" not in s
    assert "name = Release" not in s and "CODE_SIGN_STYLE = Automatic" in s
    assert "RUNTIME_QEMU_LINKED=1" in s and "validation-exit.elf" in s
    assert "0.0.49" in s and 'CURRENT_PROJECT_VERSION = 49' in s
    scheme=ET.parse(dev/"xcshareddata/xcschemes/AndroidRuntimeDevice.xcscheme")
    for ref in scheme.findall(".//BuildableReference"):
        assert ref.attrib["ReferencedContainer"]=="container:AndroidRuntimeDevice.xcodeproj"
    guest=(app/".device-development/validation-exit.elf").read_bytes()
    assert sha(guest)==GUEST_SHA
    fails(lambda:generate(repo,kit)) # no destructive regeneration
    bad=d/"bad.zip"
    zip_kit(bad,{**files,"adapter.o":macho(1,7)})
    fails(lambda:read_kit(bad)) # digest mismatch
    sim=macho(1,7)
    zip_kit(bad,{**files,"adapter.o":sim,"SHA256SUMS":f"{sha(fw)}  {FW}RuntimeQEMU\n{sha(sim)}  adapter.o\n".encode()})
    fails(lambda:read_kit(bad)) # matching checksum, wrong platform
    # Check output packaging independently.
    out=d/"AndroidRuntime.app";(out/"Frameworks").mkdir(parents=True)
    shutil.copytree(app/".device-development/RuntimeQEMU.framework",out/"Frameworks/RuntimeQEMU.framework")
    (out/"AndroidRuntime").write_bytes(macho(2))
    (out/"validation-exit.elf").write_bytes(guest)
    (out/"Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier="org.androidruntime.dev",
          CFBundleExecutable="AndroidRuntime",CFBundlePackageType="APPL",CFBundleSupportedPlatforms=["iPhoneOS"],
          UIDeviceFamily=[2],CFBundleShortVersionString="0.0.49",CFBundleVersion="49")))
    report=inspect_development_app(out)
    assert not report["install_verified"] and not report["native_boot_verified"]
    (out/"validation-exit.elf").write_bytes(b"wrong")
    fails(lambda:inspect_development_app(out))
print("PASS: clean device-project generation, non-destructive staging, framework embed/sign settings, original fixture, simulator rejection and unsigned packaging")
