#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
src=Sources/CAndroidImage
compile() {
    cc -std=c11 -Wall -Wextra -Werror -pedantic "$@" -I "$src/include" \
       "$src/AndroidImage.c" "$src/AndroidVirtBoot.c" tests/test_virt_boot.c -lz -o "$build/test"
}
compile
"$build/test"
compile -g -O1 -fsanitize=address,undefined -fno-omit-frame-pointer
ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=0}" "$build/test"
