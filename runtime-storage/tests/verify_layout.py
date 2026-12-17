"""Independent baseline QCOW2 inspection of newly-created empty image fixtures."""
import struct
import sys
from pathlib import Path

C = 65536
ROOT = Path(sys.argv[1])
cases = {
    "min.qcow2": 1048576,
    "edge.qcow2": 536870912,
    "cross.qcow2": 536871424,
    "8GiB.qcow2": 8589934592,
    "max.qcow2": 1099511627776,
}
for name, capacity in cases.items():
    data = (ROOT / name).read_bytes()
    assert len(data) == 4 * C
    assert data[:4] == b"QFI\xfb"
    u32 = lambda pos: struct.unpack_from(">I", data, pos)[0]
    u64 = lambda pos: struct.unpack_from(">Q", data, pos)[0]
    assert u32(4) == 3 and u32(20) == 16 and u64(24) == capacity
    assert u32(36) == (capacity + C * (C // 8) - 1) // (C * (C // 8))
    assert u64(40) == 3 * C and u64(48) == C and u32(56) == 1
    assert data[72:96] == bytes(24) and u32(96) == 4 and u32(100) == 104
    assert data[104:C] == bytes(C - 104)
    assert u64(C) == 2 * C and data[C + 8:2 * C] == bytes(C - 8)
    assert struct.unpack_from(">4H", data, 2 * C) == (1, 1, 1, 1)
    assert data[2 * C + 8:] == bytes(2 * C - 8)
    print(f"PASS: {name}: virtual={capacity}, initial file={len(data)}, no guest allocations")
