#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
life=../runtime-vm-lifecycle/Sources/CRuntimeVMLifecycle
cc -std=c11 -Wall -Wextra -Werror -pthread -DRUNTIME_VALIDATION_TEST=1 -I "$life/include" \
   "$life/RuntimeVMLifecycle.c" RuntimeQEMUPinnedAdapter.c tests/test_pinned_adapter.c -o "$build/test"
"$build/test" force
"$build/test" graceful
python3 make_guests.py "$build/guest"
python3 - "$build" <<'PY'
import pathlib,struct,sys
p=pathlib.Path(sys.argv[1])/"guest"
for f in p.glob("*.elf"):
    b=f.read_bytes()
    assert b[:4]==b"\x7fELF" and struct.unpack_from("<H",b,18)[0]==183
    assert struct.unpack_from("<Q",b,24)[0]==0x40080000
    assert len(b)>4096
assert (p/"validation-hold.elf").read_bytes()!=(p/"validation-exit.elf").read_bytes()
print("PASS: distinct AArch64 hold and exit guest fixtures")
PY
python3 - <<'PY'
import json,subprocess,sys
d={"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-0":[
 {"name":"iPhone 17","state":"Booted","isAvailable":True,"udid":"phone"},
 {"name":"iPad (A16)","state":"Shutdown","isAvailable":True,"udid":"ipad"},
 {"name":"iPad Pro","state":"Booted","isAvailable":False,"udid":"unavailable"}]}}
assert subprocess.check_output([sys.executable,"select_ipad.py"],input=json.dumps(d).encode()).decode().strip()=="ipad"
print("PASS: simulator selection excludes iPhone and unavailable devices")
PY
python3 tests/test_restore.py
