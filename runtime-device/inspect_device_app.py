#!/usr/bin/env python3
"""Verify unlinked unsigned device-shell build, never sign or install it."""
import argparse,pathlib,plistlib,struct,json,hashlib

def inspect_macho(data):
    if len(data)<32: raise ValueError("short Mach-O")
    magic,cpu,_,kind,ncmds,size,_,_=struct.unpack_from("<8I",data)
    if (magic,cpu,kind)!=(0xfeedfacf,0x0100000c,2):
        raise ValueError("expected thin arm64 Mach-O executable")
    if ncmds>4096 or 32+size>len(data):raise ValueError("invalid commands")
    pos=32;platforms=[];deps=[]
    dylib_commands={0xc,0x18|0x80000000,0x1f|0x80000000,0x20,0x23|0x80000000}
    for _ in range(ncmds):
        if pos+8>32+size:raise ValueError("short command")
        cmd,n=struct.unpack_from("<II",data,pos)
        if n<8 or pos+n>32+size:raise ValueError("bad command size")
        if cmd==0x32:
            if n<24:raise ValueError("short build version")
            platforms.append(struct.unpack_from("<I",data,pos+8)[0])
        if cmd in dylib_commands:
            if n<24:raise ValueError("short dylib command")
            off=struct.unpack_from("<I",data,pos+8)[0]
            if off<24 or off>=n:raise ValueError("bad dylib name offset")
            deps.append(data[pos+off:pos+n].split(b"\0",1)[0].decode("utf-8"))
        pos+=n
    if pos!=32+size or platforms!=[2]:raise ValueError("not physical iOS/iPadOS device platform")
    if any("runtimeqemu" in d.lower() for d in deps):raise ValueError("unexpected native QEMU dependency")
    return deps

def inspect_app(root):
    p=pathlib.Path(root)
    info=plistlib.loads((p/"Info.plist").read_bytes())
    if info.get("CFBundleIdentifier")!="org.androidruntime.dev":raise ValueError("unexpected bundle identifier")
    if info.get("CFBundleShortVersionString")!="0.0.47" or str(info.get("CFBundleVersion"))!="47":
        raise ValueError("unexpected build version")
    if info.get("CFBundleExecutable")!="AndroidRuntime" or info.get("CFBundlePackageType")!="APPL":
        raise ValueError("not expected App")
    if info.get("CFBundleSupportedPlatforms")!=["iPhoneOS"] or info.get("UIDeviceFamily")!=[2]:
        raise ValueError("not iPad device app")
    if (p/"embedded.mobileprovision").exists() or any("runtimeqemu" in x.name.lower() for x in p.rglob("*")):
        raise ValueError("unexpected signing profile or QEMU framework")
    data=(p/"AndroidRuntime").read_bytes()
    deps=inspect_macho(data)
    return {"status":"unsigned-device-shell-only","version":"0.0.47","architecture":"arm64",
            "platform":"iOS device","native_qemu_linked":False,"executable_sha256":hashlib.sha256(data).hexdigest(),
            "dependencies":deps,"install_verified":False,"android_boot_verified":False}

if __name__=="__main__":
    a=argparse.ArgumentParser();a.add_argument("app",type=pathlib.Path)
    args=a.parse_args(); print(json.dumps(inspect_app(args.app),indent=2))
