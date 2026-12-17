#!/usr/bin/env python3
"""Compile the original lifecycle adapter using QEMU's own target flags/headers."""
import argparse
import json
from pathlib import Path
import shlex
import subprocess

def adapter_command(database, bridge, adapter, includes, output, compiler):
    bridge, adapter, output, compiler = map(lambda x: Path(x).resolve(),
                                           (bridge, adapter, output, compiler))
    matches = []
    for item in database:
        directory = Path(item["directory"])
        if (directory / item["file"]).resolve() == bridge:
            matches.append(item)
    if len(matches) != 1:
        raise ValueError("expected one runtime-bridge compile entry")
    entry = matches[0]
    cwd = Path(entry["directory"])
    original = entry.get("arguments") or shlex.split(entry["command"])
    if Path(original[0]).resolve() != compiler:
        raise ValueError("unexpected QEMU target compiler")
    args = [original[0]]
    source_count = output_count = 0
    i = 1
    while i < len(original):
        flag = original[i]
        if flag in ("-MF", "-MT", "-MQ", "-o"):
            if i + 1 >= len(original):
                raise ValueError("truncated compiler flag")
            if flag == "-o":
                args.extend(["-o", str(output)])
                output_count += 1
            i += 2
            continue
        if flag in ("-MD", "-MMD", "-MP"):
            i += 1
            continue
        if not flag.startswith("-") and (cwd / flag).resolve() == bridge:
            args.append(str(adapter))
            source_count += 1
        else:
            args.append(flag)
        i += 1
    if source_count != 1 or output_count != 1 or "-c" not in args:
        raise ValueError("cannot safely reuse QEMU compile command")
    args.extend("-I" + str(Path(x).resolve()) for x in includes)
    return cwd, args

def main():
    p = argparse.ArgumentParser()
    p.add_argument("build", type=Path)
    p.add_argument("compiler", type=Path)
    p.add_argument("repo", type=Path)
    p.add_argument("output", type=Path)
    a = p.parse_args()
    module = a.repo.resolve() / "runtime-vm-lifecycle"
    cwd, cmd = adapter_command(
        json.loads((a.build / "compile_commands.json").read_text()),
        a.build.parent / "system/runtime-bridge.c",
        module / "integration/RuntimeQEMUAdapter.c",
        [module / "integration", module / "Sources/CRuntimeVMLifecycle/include"],
        a.output, a.compiler)
    subprocess.run(cmd, cwd=cwd, check=True)

if __name__ == "__main__":
    main()
