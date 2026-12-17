#!/usr/bin/env python3
"""Package a verified existing device App into an unsigned IPA for authorized signing.

Never modifies the App, requests credentials, signs it, or installs it.
"""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import stat
import tempfile
import zipfile

from inspect_device_app import inspect_app as inspect_shell
from inspect_linked_app import inspect_app as inspect_linked
from inspect_development_app import inspect_development_app

INSPECTORS = {
    "0.0.47": inspect_shell,
    "0.0.48": inspect_linked,
    "0.0.49": inspect_development_app,
}
PREFIX = "Payload/AndroidRuntime.app/"
MAX_BYTES = 512 * 1024 * 1024
MAX_FILES = 10000

def file_digest(path):
    with Path(path).open("rb") as f:
        h = hashlib.sha256()
        for chunk in iter(lambda:f.read(1024*1024), b""):
            h.update(chunk)
        return h.hexdigest()

def verify_archive(path, expected):
    with zipfile.ZipFile(path) as archive:
        names=archive.namelist()
        if len(names)!=len(set(names)) or set(names)!=set(expected):
            raise ValueError("IPA member set mismatch")
        for info in archive.infolist():
            if info.is_dir() or not info.filename.startswith(PREFIX):
                raise ValueError("unexpected IPA member")
            h=hashlib.sha256()
            with archive.open(info) as f:
                for chunk in iter(lambda:f.read(1024*1024), b""):
                    h.update(chunk)
            digest, mode = expected[info.filename]
            if h.hexdigest()!=digest or stat.S_IMODE(info.external_attr>>16)!=mode:
                raise ValueError("IPA content/permissions mismatch: "+info.filename)

def package(app, output, version):
    app=Path(app)
    output=Path(output)
    if version not in INSPECTORS:
        raise ValueError("unsupported App build version")
    if app.name!="AndroidRuntime.app" or not app.is_dir() or app.is_symlink():
        raise ValueError("expected AndroidRuntime.app directory")
    if output.suffix.lower()!=".ipa" or output.exists() or output.is_symlink():
        raise ValueError("output must be a new .ipa file")
    if output.resolve().is_relative_to(app.resolve()):
        raise ValueError("output cannot be placed inside App bundle")
    files=[]
    total=0
    folded=set()
    for p in sorted(app.rglob("*")):
        if p.is_symlink():
            raise ValueError("symlink in App bundle: "+str(p))
        if p.is_dir():
            continue
        s=p.stat()
        if not stat.S_ISREG(s.st_mode):
            raise ValueError("nonregular App member")
        rel=p.relative_to(app).as_posix()
        if any(c in rel for c in ("\\","\x00","\r","\n")):
            raise ValueError("unsafe archive member name")
        if rel.casefold() in folded:
            raise ValueError("case-colliding App member")
        folded.add(rel.casefold())
        if p.name=="embedded.mobileprovision" or p.name.endswith(".mobileprovision"):
            raise ValueError("unexpected provisioning profile")
        total+=s.st_size
        files.append((p, PREFIX+rel, 0o755 if s.st_mode&0o111 else 0o644))
        if total>MAX_BYTES or len(files)>MAX_FILES:
            raise ValueError("App bundle exceeds packaging limit")
    report=INSPECTORS[version](app)
    if not (app/"AndroidRuntime").stat().st_mode&0o111:
        raise ValueError("App executable missing execute permission")
    linked=report["native_qemu_linked"]
    if linked and not (app/"Frameworks/RuntimeQEMU.framework/RuntimeQEMU").stat().st_mode&0o111:
        raise ValueError("Framework binary missing execute permission")
    # Never write output until the complete archive has been verified.
    output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".ipa-stage-",dir=output.parent) as td:
        stage=Path(td)/"app.ipa"
        expected={}
        with zipfile.ZipFile(stage,"w",compression=zipfile.ZIP_DEFLATED,compresslevel=6) as z:
            for p,name,mode in files:
                expected[name]=(file_digest(p),mode)
                info=zipfile.ZipInfo.from_file(p,arcname=name)
                info.create_system=3
                info.external_attr=(stat.S_IFREG|mode)<<16
                info.compress_type=zipfile.ZIP_DEFLATED
                with p.open("rb") as f,z.open(info,"w",force_zip64=False) as dest:
                    for chunk in iter(lambda:f.read(1024*1024),b""):
                        dest.write(chunk)
        verify_archive(stage,expected)
        # Exclusive creation; no overwriting an existing IPA.
        with output.open("xb") as dest,stage.open("rb") as src:
            try:
                for chunk in iter(lambda:src.read(1024*1024),b""):
                    dest.write(chunk)
            except BaseException:
                dest.close()
                output.unlink(missing_ok=True)
                raise
    return {"status":"unsigned-ipa-requires-authorized-signing",
            "app_version":version,"ipa_sha256":file_digest(output),
            "ipa_bytes":output.stat().st_size,"files":len(files),
            "native_qemu_linked":linked,
            "requires_development_signing":True,"install_verified":False,
            "runtime_verified":False,"android_boot_verified":False}

if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("app",type=Path)
    p.add_argument("output",type=Path)
    p.add_argument("--version",required=True,choices=INSPECTORS)
    a=p.parse_args()
    print(json.dumps(package(a.app,a.output,a.version),indent=2))
