#!/usr/bin/env python3
"""Restore only the exact existing x86_64 simulator framework; never build QEMU."""
import argparse, hashlib, io, pathlib, struct, tarfile, zipfile

ZIP_SHA = "97b4affc463bde4f0b9907b518582f85597f430fcb590a260120990b2bd0159c"
FW_SHA = "05abfdf61775190f143ba07840193449c8881b0e7e4b622c4d58473e95d56440"
SOURCE = "QEMU v10.2.0: 698104725efad4b29079d857dfdebbd804e34c99"
PREFIX = "RuntimeCoreProbe.app/Frameworks/RuntimeQEMU.framework/"
FRAMEWORK_FILES = ("RuntimeQEMU", "Info.plist", "Headers/RuntimeQEMU.h", "Modules/module.modulemap")
REQUIRED = [
    "qemu_init", "qemu_main_loop", "qemu_cleanup", "qmp_stop", "qmp_cont",
    "error_get_pretty", "error_free", "runstate_is_running",
    "qemu_system_powerdown_request", "qemu_system_shutdown_request",
    "timer_init_full", "timer_mod_ns", "timer_del", "timer_deinit", "qemu_clock_get_ns",
    "bql_unlock", "replay_mutex_unlock", "rcu_register_thread", "rcu_unregister_thread",
    "runtime_qemu_abi_version", "runtime_qemu_is_tci"
]
def sha(data): return hashlib.sha256(data).hexdigest()

def check_macho(blob):
    if len(blob) < 32: raise ValueError("short Mach-O")
    magic,cpu,_,kind,ncmds,size,_,_ = struct.unpack_from("<8I",blob)
    if (magic,cpu,kind) != (0xfeedfacf,0x01000007,6):
        raise ValueError("not thin x86_64 Mach-O dylib")
    if ncmds>4096 or 32+size>len(blob): raise ValueError("bad commands")
    pos=32; platforms=[]
    for _ in range(ncmds):
        if pos+8>32+size: raise ValueError("short load command")
        cmd,n=struct.unpack_from("<II",blob,pos)
        if n<8 or pos+n>32+size: raise ValueError("bad command size")
        if cmd==0x32:
            if n<24: raise ValueError("bad build version")
            platforms.append(struct.unpack_from("<I",blob,pos+8)[0])
        pos+=n
    if pos!=32+size or platforms!=[7]: raise ValueError("not iOS simulator build")

def restore(source, dest):
    source=pathlib.Path(source); dest=pathlib.Path(dest)
    archive=None
    if source.is_file():
        if sha(source.read_bytes())!=ZIP_SHA: raise ValueError("backup ZIP SHA-256 mismatch")
        archive=zipfile.ZipFile(source)
        def read(name):
            entries=[z for z in archive.infolist() if z.filename==name]
            if len(entries)!=1 or entries[0].file_size>32*1024*1024: raise ValueError("bad ZIP member "+name)
            return archive.read(entries[0])
    else:
        def read(name):
            p=source/name
            if not p.is_file() or p.is_symlink() or p.stat().st_size>32*1024*1024: raise ValueError("bad artifact member "+name)
            return p.read_bytes()
    try:
        checks={
            "integration-results.txt":"PASS: paused ARM64 VM lifecycle on simulator (pthread)",
            "runtime-results.txt":"VM_PROBE_RESULT=0",
            "provenance/source-revisions.txt":SOURCE,
            "vm-stages.txt":"PASS: qemu_cleanup returned",
        }
        provenance={}
        for name, value in checks.items():
            data=read(name); provenance[name]=data
            # v35 VM stages use "calling qemu_cleanup", followed by the
            # exact successful lifecycle line, not a standalone return line.
            if name=="vm-stages.txt": value="PASS: paused ARM64 VM initialized and shut down"
            if value not in data.decode().splitlines(): raise ValueError("missing provenance "+name)
        if not {"ABI=1","TCI=1","MODE=pthread","VM_PROBE_RESULT=0"}.issubset(
                provenance["runtime-results.txt"].decode().splitlines()):
            raise ValueError("runtime probe result mismatch")
        symbols=read("framework-exported-symbols.txt").decode()
        exported={line.split()[-1] for line in symbols.splitlines() if line.split()}
        missing=[s for s in REQUIRED if "_"+s not in exported]
        if missing: raise ValueError("missing exported symbols "+str(missing))
        tar_data=read("RuntimeCoreProbe-app.tar.gz")
        with tarfile.open(fileobj=io.BytesIO(tar_data),mode="r:gz") as tar:
            contents={}
            for name in FRAMEWORK_FILES:
                members=[x for x in tar.getmembers() if x.name==PREFIX+name]
                if len(members)!=1 or not members[0].isfile() or members[0].size>64*1024*1024:
                    raise ValueError("invalid framework member "+name)
                contents[name]=tar.extractfile(members[0]).read()
        if sha(contents["RuntimeQEMU"])!=FW_SHA: raise ValueError("framework SHA-256 mismatch")
        check_macho(contents["RuntimeQEMU"])
        dest.mkdir(parents=True,exist_ok=False)
        for name,data in contents.items():
            p=dest/"RuntimeQEMU.framework"/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(data)
        (dest/"RuntimeQEMU.framework/RuntimeQEMU").chmod(0o755)
        for name,data in provenance.items():
            p=dest/"provenance"/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(data)
        (dest/"framework.sha256").write_text(FW_SHA+"  RuntimeQEMU.framework/RuntimeQEMU\n")
        print("PASS: exact v0.0.35 x86_64 iOS simulator framework, pinned SHA-256 and required symbols")
    finally:
        if archive: archive.close()

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("source",help="downloaded artifact directory or exact backup ZIP")
    parser.add_argument("destination",help="new output directory")
    args=parser.parse_args()
    restore(args.source,args.destination)
