#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
base="${RUNTIME_REPO_ROOT:-..}"
disk="$base/runtime-storage/Sources/CRuntimeDisk"
config="$base/runtime-vm-config/Sources/CRuntimeVMConfig"
life="$base/runtime-vm-lifecycle/Sources/CRuntimeVMLifecycle"
log="$base/runtime-vm-diagnostics/Sources/CRuntimeDiagnostics"
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
cc -std=c11 -Wall -Wextra -Werror -I App App/RuntimeAppBackend.c tests/test_unlinked.c -o "$build/unlinked"
"$build/unlinked"
echo "PASS: unlinked App bridge returns NULL (no simulated boot)"
compile() {
  cc -std=c11 -Wall -Wextra -Werror -pthread -DRUNTIME_QEMU_LINKED=1 "$@" \
    -I App -I "$disk/include" -I "$config/include" -I "$life/include" -I "$log/include" \
    "$disk/RuntimeDisk.c" "$config/RuntimeVMConfig.c" "$life/RuntimeVMLifecycle.c" \
    "$log/RuntimeDiagnostics.c" App/RuntimeAppBackend.c tests/test_app_integration.c -o "$build/integration"
}
compile
"$build/integration"
compile -g -O1 -fsanitize=address,undefined -fno-omit-frame-pointer
ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=0}" "$build/integration"
python3 tests/verify_project.py
