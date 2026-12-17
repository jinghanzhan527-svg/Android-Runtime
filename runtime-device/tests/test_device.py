import importlib.util,struct,tempfile,pathlib,plistlib
spec=importlib.util.spec_from_file_location("device",pathlib.Path(__file__).resolve().parents[1]/"inspect_device_app.py")
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
def macho(cpu=0x0100000c,platform=2,dep=None):
    commands=struct.pack("<6I",0x32,24,platform,0,0,0)
    count=1
    if dep:
        name=dep.encode()+b"\0"
        size=(24+len(name)+7)//8*8
        commands+=struct.pack("<6I",0xc,size,24,0,0,0)+name+bytes(size-24-len(name))
        count+=1
    return struct.pack("<8I",0xfeedfacf,cpu,0,2,count,len(commands),0,0)+commands
assert m.inspect_macho(macho(dep="/usr/lib/libSystem.B.dylib"))==["/usr/lib/libSystem.B.dylib"]
for bad in [macho(cpu=0x01000007),macho(platform=7),macho(dep="@rpath/RuntimeQEMU.framework/RuntimeQEMU"),b"bad"]:
    try:m.inspect_macho(bad)
    except ValueError:pass
    else:raise AssertionError("incorrectly accepted incompatible binary")
with tempfile.TemporaryDirectory() as d:
    p=pathlib.Path(d)
    (p/"Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier="org.androidruntime.dev",
        CFBundleShortVersionString="0.0.47",CFBundleVersion="47",CFBundleExecutable="AndroidRuntime",
        CFBundlePackageType="APPL",CFBundleSupportedPlatforms=["iPhoneOS"],UIDeviceFamily=[2])))
    (p/"AndroidRuntime").write_bytes(macho())
    assert m.inspect_app(p)["native_qemu_linked"] is False
    (p/"embedded.mobileprovision").touch()
    try:m.inspect_app(p)
    except ValueError:pass
    else:raise AssertionError("accepted provisioning artifact")
print("PASS: arm64 physical platform gate, simulator/Intel rejection, dependency and provisioning checks (synthetic Mach-O)")
