"""Test IPA layout and refusal cases using synthetic Mach-O only."""
import hashlib
from pathlib import Path
import plistlib
import struct
import sys
import tempfile
import zipfile

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from package_device_ipa import package, PREFIX, verify_archive
from inspect_linked_app import QEMU
from prepare_device_project import GUEST_SHA

def macho(kind, platform=2, linked=True):
    def cmd(code,name):
        b=name.encode()+b"\0";n=(24+len(b)+7)//8*8
        return struct.pack("<6I",code,n,24,0,0,0)+b+bytes(n-24-len(b))
    cs=[struct.pack("<6I",0x32,24,platform,0,0,0)]
    if kind==6: cs.append(cmd(0xd,QEMU))
    if kind==2 and linked:
        cs.append(cmd(0xc,QEMU))
        s=b"@executable_path/Frameworks\0";n=(12+len(s)+7)//8*8
        cs.append(struct.pack("<3I",0x8000001c,n,12)+s+bytes(n-12-len(s)))
    data=b"".join(cs)
    return struct.pack("<8I",0xfeedfacf,0x0100000c,0,kind,len(cs),len(data),0,0)+data

def fails(fn):
    try: fn()
    except ValueError: return
    raise AssertionError("accepted invalid package input")

def info(app,version):
    (app/"Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier="org.androidruntime.dev",
        CFBundleExecutable="AndroidRuntime",CFBundlePackageType="APPL",
        CFBundleSupportedPlatforms=["iPhoneOS"],UIDeviceFamily=[2],
        CFBundleShortVersionString=version,CFBundleVersion=version.split(".")[-1])))

with tempfile.TemporaryDirectory() as d:
    d=Path(d); app=d/"AndroidRuntime.app";app.mkdir()
    exe=app/"AndroidRuntime"
    info(app,"0.0.47"); exe.write_bytes(macho(2,linked=False));exe.chmod(0o755)
    output=d/"shell.ipa"
    r=package(app,output,"0.0.47")
    assert not r["native_qemu_linked"] and not r["install_verified"]
    with zipfile.ZipFile(output) as z:
        assert set(z.namelist())=={PREFIX+"AndroidRuntime",PREFIX+"Info.plist"}
        assert z.getinfo(PREFIX+"AndroidRuntime").external_attr>>16&0o111
        assert z.testzip() is None
    fails(lambda:package(app,output,"0.0.47"))
    fails(lambda:package(app,d/"wrong.ipa","0.0.48"))
    exe.write_bytes(macho(2,7,False))
    fails(lambda:package(app,d/"simulator.ipa","0.0.47"))
    exe.write_bytes(macho(2,linked=False))
    (app/"external").symlink_to(output)
    fails(lambda:package(app,d/"symlink.ipa","0.0.47"))
    (app/"external").unlink()
    (app/"embedded.mobileprovision").touch()
    fails(lambda:package(app,d/"profile.ipa","0.0.47"))
    (app/"embedded.mobileprovision").unlink()
    fw=app/"Frameworks/RuntimeQEMU.framework";fw.mkdir(parents=True)
    (fw/"Info.plist").write_bytes(plistlib.dumps(dict(CFBundlePackageType="FMWK",
        CFBundleExecutable="RuntimeQEMU",CFBundleSupportedPlatforms=["iPhoneOS"],
        CFBundleShortVersionString="0.0.48",CFBundleIdentifier="org.runtimelab.qemucore")))
    (fw/"RuntimeQEMU").write_bytes(macho(6));(fw/"RuntimeQEMU").chmod(0o755)
    exe.write_bytes(macho(2));info(app,"0.0.48")
    output=d/"linked.ipa"
    r=package(app,output,"0.0.48")
    assert r["native_qemu_linked"]
    with zipfile.ZipFile(output) as z:
        assert z.read(PREFIX+"Frameworks/RuntimeQEMU.framework/RuntimeQEMU")==macho(6)
    info(app,"0.0.49")
    # Generate exact original device test guest rather than inventing evidence.
    import importlib.util
    spec=importlib.util.spec_from_file_location("guests",Path(__file__).resolve().parents[2]/"runtime-validation/make_guests.py")
    m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
    guest=m.guest(False);assert hashlib.sha256(guest).hexdigest()==GUEST_SHA
    (app/"validation-exit.elf").write_bytes(guest)
    output=d/"development.ipa"
    r=package(app,output,"0.0.49")
    assert r["native_qemu_linked"] and not r["runtime_verified"]
    with zipfile.ZipFile(output) as z:
        assert z.read(PREFIX+"validation-exit.elf")==guest
    (app/"validation-exit.elf").write_bytes(b"wrong")
    fails(lambda:package(app,d/"bad-guest.ipa","0.0.49"))
    assert not (d/"bad-guest.ipa").exists()
print("PASS: standard IPA layout, all three physical builds, intact embedded framework/guest, executable permissions, simulator/symlink/provisioning rejection, no overwrite")
