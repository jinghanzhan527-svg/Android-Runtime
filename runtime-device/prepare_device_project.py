#!/usr/bin/env python3
"""Generate a separate physical-device Xcode project from your trusted v48 link kit.

No signing identity, provisioning profile, credential or entitlement is created.
"""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import shutil
import stat
import tempfile
import zipfile

from inspect_linked_app import inspect_framework, inspect_image

REV = "698104725efad4b29079d857dfdebbd804e34c99"
GUEST_SHA = "043bfebd722d17be58d2036bc82fabf3eeb261c3bc46cfc59143fcf467f9903b"
PROJECT = "AndroidRuntimeDevice.xcodeproj"
KIT_DIR = ".device-development"
FW = "RuntimeQEMU.framework/"
FILES = {
    FW+"RuntimeQEMU": 64*1024*1024,
    FW+"Info.plist": 64*1024,
    FW+"Headers/RuntimeQEMU.h": 64*1024,
    FW+"Modules/module.modulemap": 64*1024,
    "adapter.o": 8*1024*1024,
    "SHA256SUMS": 4096,
    "framework-report.json": 64*1024,
    "qemu-revision.txt": 1024,
}

def digest(data):
    return hashlib.sha256(data).hexdigest()

def read_kit(source):
    source = Path(source)
    result = {}
    if source.is_file():
        with zipfile.ZipFile(source) as archive:
            for name, limit in FILES.items():
                matches = [i for i in archive.infolist() if i.filename == "link-kit/"+name]
                if len(matches) != 1 or not 0 < matches[0].file_size <= limit:
                    raise ValueError("missing or oversized kit member: "+name)
                mode = matches[0].external_attr >> 16
                if stat.S_ISLNK(mode) or matches[0].is_dir():
                    raise ValueError("invalid kit member: "+name)
                result[name] = archive.read(matches[0])
    else:
        for name, limit in FILES.items():
            p = source/name
            if any((source/Path(*Path(name).parts[:i])).is_symlink() for i in range(1,len(Path(name).parts)+1)):
                raise ValueError("symlink in kit: "+name)
            if not p.is_file() or not 0 < p.stat().st_size <= limit:
                raise ValueError("missing or oversized kit member: "+name)
            result[name] = p.read_bytes()
    sums = {}
    for line in result["SHA256SUMS"].decode().splitlines():
        parts = line.split()
        if len(parts) != 2 or parts[1] in sums:
            raise ValueError("invalid kit checksum manifest")
        sums[parts[1]] = parts[0]
    expected = {name:digest(result[name]) for name in (FW+"RuntimeQEMU","adapter.o")}
    if sums != expected:
        raise ValueError("link kit binary checksum mismatch")
    if result["qemu-revision.txt"].decode().strip() != REV:
        raise ValueError("unexpected QEMU source revision")
    report = json.loads(result["framework-report.json"])
    if report.get("sha256") != expected[FW+"RuntimeQEMU"] or report.get("architecture") != "arm64" or report.get("platform") != "iOS device":
        raise ValueError("link kit framework report mismatch")
    inspect_image(result[FW+"RuntimeQEMU"], 6)
    inspect_image(result["adapter.o"], 1)
    return result

def project_text(text):
    def change(old,new,count=1):
        nonlocal text
        if text.count(old) != count:
            raise ValueError("unexpected base Xcode project layout: "+old)
        text=text.replace(old,new)
    # The generated project has independent settings; do not alter the default project.
    change("A10000000000000000000006, A10000000000000000000007","A10000000000000000000006")
    change("A10000000000000000000011, A10000000000000000000012","A10000000000000000000011")
    change("defaultConfigurationName = Release;","defaultConfigurationName = Debug;",2)
    import re
    for id_ in ("A10000000000000000000007","A10000000000000000000012"):
        text,n=re.subn(r"^    "+id_+r" = \{isa = XCBuildConfiguration;[\s\S]*?name = Release; \};\n","",text, count=1,flags=re.M)
        if n != 1: raise ValueError("missing release configuration")
    change("A10000000000000000000008, A10000000000000000000004",
           "A10000000000000000000008, A10000000000000000000004, A10000000000000000000030, A10000000000000000000031")
    change("A1000000000000000000000B, A1000000000000000000000C, A1000000000000000000000D",
           "A1000000000000000000000B, A1000000000000000000000C, A1000000000000000000000D, A10000000000000000000034")
    change("files = (A10000000000000000000022);","files = (A10000000000000000000022, A10000000000000000000032);")
    change("isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ();",
           "isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (A10000000000000000000035);")
    objects = """
    A10000000000000000000030 = {isa = PBXFileReference; lastKnownFileType = wrapper.framework; path = ".device-development/RuntimeQEMU.framework"; sourceTree = SOURCE_ROOT; };
    A10000000000000000000031 = {isa = PBXFileReference; lastKnownFileType = file; path = ".device-development/validation-exit.elf"; sourceTree = SOURCE_ROOT; };
    A10000000000000000000032 = {isa = PBXBuildFile; fileRef = A10000000000000000000030; };
    A10000000000000000000033 = {isa = PBXBuildFile; fileRef = A10000000000000000000030; settings = {ATTRIBUTES = (CodeSignOnCopy, RemoveHeadersOnCopy); }; };
    A10000000000000000000034 = {isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 10; files = (A10000000000000000000033); name = "Embed Frameworks"; runOnlyForDeploymentPostprocessing = 0; };
    A10000000000000000000035 = {isa = PBXBuildFile; fileRef = A10000000000000000000031; };
"""
    change(" };\n rootObject =",objects+" };\n rootObject =")
    change("MARKETING_VERSION = 0.0.47;","MARKETING_VERSION = 0.0.49;")
    change("CURRENT_PROJECT_VERSION = 47;","CURRENT_PROJECT_VERSION = 49;")
    change('SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";','''SUPPORTED_PLATFORMS = iphoneos;
        SDKROOT = iphoneos;
        ARCHS = arm64;
        ONLY_ACTIVE_ARCH = NO;
        ENABLE_DEBUG_DYLIB = NO;
        CODE_SIGN_STYLE = Automatic;
        LD_RUNPATH_SEARCH_PATHS = ("$(inherited)", "@executable_path/Frameworks");
        FRAMEWORK_SEARCH_PATHS = ("$(inherited)", "$(PROJECT_DIR)/.device-development");
        OTHER_LDFLAGS = ("$(inherited)", "$(PROJECT_DIR)/.device-development/adapter.o");''')
    change('GCC_PREPROCESSOR_DEFINITIONS = ("$(inherited)");','GCC_PREPROCESSOR_DEFINITIONS = ("$(inherited)", "RUNTIME_QEMU_LINKED=1");')
    return text

def generate(repo, source):
    repo = Path(repo).resolve()
    app = repo/"runtime-app"
    base = app/"AndroidRuntime.xcodeproj"
    dest = app/PROJECT
    kit = app/KIT_DIR
    if dest.exists() or kit.exists() or dest.is_symlink() or kit.is_symlink():
        raise ValueError("generated project/kit already exists; preserve it or remove it explicitly before regenerating")
    files = read_kit(source)
    text = project_text((base/"project.pbxproj").read_text())
    scheme = (base/"xcshareddata/xcschemes/AndroidRuntime.xcscheme").read_text()
    scheme = scheme.replace("container:AndroidRuntime.xcodeproj","container:"+PROJECT)
    scheme = scheme.replace('buildConfiguration="Release"','buildConfiguration="Debug"').replace('buildForArchiving="YES"','buildForArchiving="NO"')
    spec=importlib.util.spec_from_file_location("make_guests",repo/"runtime-validation/make_guests.py")
    module=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    guest=module.guest(False)
    if digest(guest) != GUEST_SHA: raise ValueError("built-in guest digest mismatch")
    with tempfile.TemporaryDirectory(prefix=".device-stage-",dir=app) as folder:
        stage=Path(folder)
        staged_kit=stage/KIT_DIR
        staged_kit.mkdir()
        for name,data in files.items():
            p=staged_kit/name
            p.parent.mkdir(parents=True,exist_ok=True)
            p.write_bytes(data)
        (staged_kit/FW/"RuntimeQEMU").chmod(0o755)
        inspect_framework(staged_kit/FW)
        (staged_kit/"validation-exit.elf").write_bytes(guest)
        staged_project=stage/PROJECT
        schemes=staged_project/"xcshareddata/xcschemes"
        schemes.mkdir(parents=True)
        (staged_project/"project.pbxproj").write_text(text)
        (schemes/"AndroidRuntimeDevice.xcscheme").write_text(scheme)
        staged_kit.rename(kit)
        try: staged_project.rename(dest)
        except Exception:
            shutil.rmtree(kit)
            raise
    print("PASS: generated separate arm64 device project with linked and embedded framework, original ARM64 guest, and automatic signing selection")
    print(dest)

if __name__ == "__main__":
    p=argparse.ArgumentParser()
    p.add_argument("link_kit",type=Path)
    args=p.parse_args()
    generate(Path(__file__).resolve().parents[1],args.link_kit)
