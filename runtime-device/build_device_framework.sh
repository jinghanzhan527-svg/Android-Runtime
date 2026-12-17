#!/bin/bash
# Cross-build only: no simulator launch, no signing credentials, no device execution.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
SOURCE="$ROOT/work/device-input"
OUT="$ROOT/output"
QEMU="$ROOT/work/qemu"
B="$ROOT/work/ios-tools"
P="$SOURCE/sdk/device"
mkdir -p "$OUT" "$B"
test "$(uname -s)" = Darwin
HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in x86_64|arm64) ;; *) exit 1;; esac
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
MACSDK="$(xcrun --sdk macosx --show-sdk-path)"
xcodebuild -version | tee "$OUT/xcode.txt"
xcrun --sdk iphoneos --show-sdk-version | tee -a "$OUT/xcode.txt"
for LIB in "$P"/lib/*.a; do
    test "$(lipo -archs "$LIB")" = arm64
done
test -s "$P/lib/libglib-2.0.a"
test -s "$P/lib/libpixman-1.a"
git clone --depth 1 --branch v10.2.0 https://github.com/qemu/qemu.git "$QEMU"
REV="$(git -C "$QEMU" rev-parse HEAD)"
test "$REV" = 698104725efad4b29079d857dfdebbd804e34c99
echo "$REV" > "$OUT/qemu-revision.txt"
for patch in qemu-framework-meson.patch qemu-tci-no-jit.patch qemu-darwin-statfs-header.patch qemu-init-checkpoints.patch; do
    git -C "$QEMU" apply --check "$SOURCE/$patch"
    git -C "$QEMU" apply "$SOURCE/$patch"
done
cp "$SOURCE/runtime-bridge.c" "$QEMU/system/"
python3 -m venv "$ROOT/work/venv"
"$ROOT/work/venv/bin/python" -m pip install --disable-pip-version-check meson==1.8.2 ninja==1.11.1.4
PY="$ROOT/work/venv/bin/python"
NINJA="$ROOT/work/venv/bin/ninja"
CC_REAL="$(xcrun --sdk iphoneos --find clang)"
CXX_REAL="$(xcrun --sdk iphoneos --find clang++)"
HOST_REAL="$(xcrun --sdk macosx --find clang)"
PKG_REAL="$(command -v pkg-config)"
printf '#!/bin/sh\nexec "%s" -target arm64-apple-ios17.0 -isysroot "%s" "$@"\n' "$CC_REAL" "$SDK" > "$B/ios-cc"
printf '#!/bin/sh\nexec "%s" -target arm64-apple-ios17.0 -isysroot "%s" "$@"\n' "$CXX_REAL" "$SDK" > "$B/ios-cxx"
printf '#!/bin/sh\nexec "%s" -target %s-apple-macos14.0 -isysroot "%s" "$@"\n' "$HOST_REAL" "$HOST_ARCH" "$MACSDK" > "$B/macos-cc"
printf '#!/bin/sh\nunset PKG_CONFIG_PATH PKG_CONFIG_SYSROOT_DIR\nexport PKG_CONFIG_LIBDIR="%s/lib/pkgconfig"\nexec "%s" "$@"\n' "$P" "$PKG_REAL" > "$B/ios-pkg-config"
chmod +x "$B/"*
export AR="$(xcrun --sdk iphoneos --find ar)"
export NM="$(xcrun --sdk iphoneos --find nm)"
export STRIP="$(xcrun --sdk iphoneos --find strip)"
export RANLIB="$(xcrun --sdk iphoneos --find ranlib)"
export PKG_CONFIG="$B/ios-pkg-config"
unset PKG_CONFIG_LIBDIR PKG_CONFIG_PATH
"$PKG_CONFIG" --modversion glib-2.0 gobject-2.0 pixman-1 libffi | tee "$OUT/device-sdk-versions.txt"
# The dependency probe is compiled for the physical device (not executed).
cat > "$ROOT/work/device-probe.c" <<'C'
#include <glib.h>
#include <glib-object.h>
#include <pixman.h>
#include <libfdt.h>
#include <sys/param.h>
#include <sys/mount.h>
int main(void) {
    struct statfs st;
    unsigned char fdt[1024] __attribute__((aligned(8)));
    GObject *object = g_object_new(G_TYPE_OBJECT, NULL);
    g_object_unref(object);
    pixman_image_t *image = pixman_image_create_bits(PIXMAN_a8r8g8b8, 1, 1, NULL, 4);
    if (!image) return 1;
    pixman_image_unref(image);
    return fdt_create_empty_tree(fdt, sizeof fdt) || fstatfs(0, &st);
}
C
# pkg-config flags refer only to the verified SDK and system libraries.
# shellcheck disable=SC2046
"$B/ios-cc" "$ROOT/work/device-probe.c" -I"$P/include/fdt" "$P/lib/libfdt.a" \
    $("$PKG_CONFIG" --cflags --libs gobject-2.0 pixman-1) -o "$ROOT/work/device-probe"
xcrun vtool -show-build "$ROOT/work/device-probe" | tee "$OUT/dependency-probe-platform.txt"
grep -E 'platform[[:space:]]+IOS$' "$OUT/dependency-probe-platform.txt"
mkdir "$QEMU/build-ios"
cd "$QEMU/build-ios"
../configure \
    --cross-prefix="$B/ios-" --cc="$B/ios-cc" --cxx="$B/ios-cxx" --objcc="$B/ios-cc" \
    --host-cc="$B/macos-cc" --cpu=aarch64 \
    --python="$PY" --ninja="$NINJA" \
    --extra-cflags="-I$P/include/fdt" --extra-ldflags="-L$P/lib" \
    --without-default-features --target-list=aarch64-softmmu \
    --enable-system --enable-tcg --enable-tcg-interpreter --enable-pixman --enable-fdt=system \
    --disable-kvm --disable-hvf --disable-cocoa --disable-user --disable-plugins --disable-modules \
    --disable-gio --disable-capstone --audio-drv-list= --disable-werror --disable-gtk --disable-sdl \
    --disable-vnc --disable-docs --disable-tools --disable-guest-agent --disable-slirp --disable-install-blobs \
    2>&1 | tee "$OUT/qemu-configure.txt"
grep -E '^#define[[:space:]]+CONFIG_TCG_INTERPRETER([[:space:]]+1)?[[:space:]]*$' config-host.h
grep -E 'TCG backend[[:space:]]*:[[:space:]]*TCI([[:space:]]|$)' "$OUT/qemu-configure.txt"
grep -E 'HVF support[[:space:]]*:[[:space:]]*NO([[:space:]]|$)' "$OUT/qemu-configure.txt"
grep -F macos-cc config-meson.native
"$NINJA" -j2 target/hexagon/gen_semantics 2>&1 | tee "$OUT/native-generator-build.txt"
xcrun vtool -show-build target/hexagon/gen_semantics | tee "$OUT/native-generator-platform.txt"
grep -E 'platform[[:space:]]+MACOS$' "$OUT/native-generator-platform.txt"
"$NINJA" -j3 libRuntimeQEMU.dylib 2>&1 | tee "$OUT/qemu-framework-build.txt"
test -s libRuntimeQEMU.dylib
# Compile against exact generated QEMU declarations, NOT v35's simulator ABI shim.
python3 "$ROOT/runtime-device/compile_device_adapter.py" "$QEMU/build-ios" "$B/ios-cc" "$ROOT" "$ROOT/work/adapter.o"
test "$(lipo -archs "$ROOT/work/adapter.o")" = arm64
xcrun vtool -show-build "$ROOT/work/adapter.o" | tee "$OUT/adapter-platform.txt"
grep -E 'platform[[:space:]]+IOS$' "$OUT/adapter-platform.txt"
FW="$ROOT/work/framework/RuntimeQEMU.framework"
mkdir -p "$FW/Headers" "$FW/Modules"
cp libRuntimeQEMU.dylib "$FW/RuntimeQEMU"
xcrun install_name_tool -id @rpath/RuntimeQEMU.framework/RuntimeQEMU "$FW/RuntimeQEMU"
xcrun nm -gU "$FW/RuntimeQEMU" > "$OUT/framework-symbols.txt"
xcrun nm -u "$FW/RuntimeQEMU" > "$OUT/framework-imports.txt"
test "$(lipo -archs "$FW/RuntimeQEMU")" = arm64
xcrun vtool -show-build "$FW/RuntimeQEMU" | tee "$OUT/framework-platform.txt"
grep -E 'platform[[:space:]]+IOS$' "$OUT/framework-platform.txt"
otool -L "$FW/RuntimeQEMU" | tee "$OUT/framework-linkage.txt"
if grep -E 'pthread_jit_write_protect|pthread_jit_write_with_callback|[[:space:]]_main$' "$OUT/framework-imports.txt" "$OUT/framework-symbols.txt"; then exit 1; fi
for symbol in runtime_qemu_abi_version runtime_qemu_is_tci qemu_init qemu_main_loop qemu_cleanup qmp_stop qmp_cont error_get_pretty error_free runstate_is_running qemu_system_powerdown_request qemu_system_shutdown_request timer_init_full timer_mod_ns timer_del timer_deinit qemu_clock_get_ns bql_unlock replay_mutex_unlock rcu_register_thread rcu_unregister_thread; do
    grep -E "[[:space:]]_$symbol$" "$OUT/framework-symbols.txt"
done
cat > "$FW/Headers/RuntimeQEMU.h" <<'C'
#ifndef RUNTIME_QEMU_H
#define RUNTIME_QEMU_H
#ifdef __cplusplus
extern "C" {
#endif
unsigned int runtime_qemu_abi_version(void);
int runtime_qemu_is_tci(void);
#ifdef __cplusplus
}
#endif
#endif
C
printf 'framework module RuntimeQEMU {\n  umbrella header "RuntimeQEMU.h"\n  export *\n}\n' > "$FW/Modules/module.modulemap"
python3 - "$FW" <<'PY'
from pathlib import Path
import plistlib,sys
p=Path(sys.argv[1])
(p/"Info.plist").write_bytes(plistlib.dumps(dict(CFBundleExecutable="RuntimeQEMU",
    CFBundleIdentifier="org.runtimelab.qemucore", CFBundleName="RuntimeQEMU",
    CFBundlePackageType="FMWK", CFBundleShortVersionString="0.0.48",
    CFBundleVersion="48", MinimumOSVersion="17.0", CFBundleSupportedPlatforms=["iPhoneOS"])))
PY
cd "$ROOT"
python3 runtime-device/inspect_linked_app.py --framework "$FW" | tee "$OUT/framework-report.json"
# Record provenance for future troubleshooting; never record secrets.
cp "$QEMU/build-ios/config-host.h" "$OUT/"
git -C "$QEMU" diff > "$OUT/qemu-applied-patches.diff"
cp "$SOURCE/runtime-bridge.c" "$OUT/"
cp "$SOURCE/QEMU-COPYING" "$OUT/"
echo 'PASS: physical device QEMU/TCI library and matching adapter compiled; execution not tested' > "$OUT/framework-status.txt"
