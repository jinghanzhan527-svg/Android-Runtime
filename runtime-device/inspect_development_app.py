#!/usr/bin/env python3
"""Validate v49 unsigned build output from generated development project."""
import argparse
import json
from pathlib import Path
import plistlib

from inspect_linked_app import inspect_framework, inspect_image
from prepare_device_project import GUEST_SHA, digest

def inspect_development_app(root):
    root=Path(root)
    info=plistlib.loads((root/"Info.plist").read_bytes())
    expected={"CFBundleIdentifier":"org.androidruntime.dev","CFBundleExecutable":"AndroidRuntime",
              "CFBundlePackageType":"APPL","CFBundleSupportedPlatforms":["iPhoneOS"],
              "UIDeviceFamily":[2],"CFBundleShortVersionString":"0.0.49"}
    if any(info.get(k)!=v for k,v in expected.items()) or str(info.get("CFBundleVersion"))!="49":
        raise ValueError("incorrect device App metadata")
    if (root/"embedded.mobileprovision").exists():
        raise ValueError("unexpected provisioning profile in unsigned CI build")
    app=inspect_image((root/"AndroidRuntime").read_bytes(),2)
    framework=inspect_framework(root/"Frameworks/RuntimeQEMU.framework")
    guest=(root/"validation-exit.elf").read_bytes()
    if digest(guest)!=GUEST_SHA:
        raise ValueError("missing or incorrect built-in guest")
    return {"status":"unsigned-device-development-build", "app":app,"framework":framework,
            "guest_sha256":GUEST_SHA,"native_qemu_linked":True,"native_boot_verified":False,
            "install_verified":False,"android_boot_verified":False}

if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("app",type=Path)
    print(json.dumps(inspect_development_app(p.parse_args().app),indent=2))
