import importlib.util,pathlib,struct,tempfile
spec=importlib.util.spec_from_file_location("prepare",pathlib.Path(__file__).resolve().parents[1]/"prepare_framework.py")
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
blob=struct.pack("<8I",0xfeedfacf,0x01000007,3,6,1,24,0,0)+struct.pack("<6I",0x32,24,7,0,0,0)
m.check_macho(blob)
for bad in (blob[:20],blob[:4]+struct.pack("<I",0x0100000c)+blob[8:],blob[:40]+struct.pack("<I",2)+blob[44:]):
    try:m.check_macho(bad)
    except ValueError:pass
    else:raise AssertionError("accepted wrong Mach-O")
with tempfile.TemporaryDirectory() as d:
    d=pathlib.Path(d);bad=d/"wrong.zip";bad.write_bytes(b"not the pinned backup")
    try:m.restore(bad,d/"out")
    except ValueError:pass
    else:raise AssertionError("accepted wrong backup")
    assert not (d/"out").exists()
print("PASS: rejects wrong architecture/platform, damaged Mach-O and unpinned archive")
