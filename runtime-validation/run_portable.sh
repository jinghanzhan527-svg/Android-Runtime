#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
disk=runtime-storage
conf=runtime-vm-config
mkdir -p "$build/disks" "$build/disks-san"
cc -std=c11 -Wall -Wextra -Werror -I "$disk/Sources/CRuntimeDisk/include" \
    "$disk/Sources/CRuntimeDisk/RuntimeDisk.c" "$disk/tests/test_runtime_disk.c" -o "$build/disk"
"$build/disk" "$build/disks"
python3 "$disk/tests/verify_layout.py" "$build/disks"
cc -std=c11 -Wall -Wextra -Werror -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer \
    -I "$disk/Sources/CRuntimeDisk/include" "$disk/Sources/CRuntimeDisk/RuntimeDisk.c" \
    "$disk/tests/test_runtime_disk.c" -o "$build/disk-san"
ASAN_OPTIONS=detect_leaks=0 "$build/disk-san" "$build/disks-san"
cc -std=c11 -Wall -Wextra -Werror -I "$conf/Sources/CRuntimeVMConfig/include" \
    "$conf/Sources/CRuntimeVMConfig/RuntimeVMConfig.c" "$conf/tests/test_vm_config.c" -o "$build/config"
"$build/config"
cc -std=c11 -Wall -Wextra -Werror -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer \
    -I "$conf/Sources/CRuntimeVMConfig/include" "$conf/Sources/CRuntimeVMConfig/RuntimeVMConfig.c" \
    "$conf/tests/test_vm_config.c" -o "$build/config-san"
ASAN_OPTIONS=detect_leaks=0 "$build/config-san"
sh runtime-vm-lifecycle/tests/run.sh
sh runtime-vm-diagnostics/tests/run.sh
sh runtime-android-images/tests/run.sh
sh runtime-android-images/tests/run-virt.sh
sh runtime-app/tests/run.sh
bash runtime-validation/tests/run.sh
sh runtime-display/tests/run.sh
python3 runtime-device/tests/test_device.py
python3 runtime-device/tests/test_linked_device.py
python3 runtime-device/tests/test_device_project.py
python3 runtime-device/tests/test_ipa_package.py
python3 runtime-device/tests/test_verify_device_ipa.py
python3 runtime-device/tests/test_renewal_assistant.py
echo 'PASS: portable v0.0.39–v0.0.52 suites and validation tooling'

