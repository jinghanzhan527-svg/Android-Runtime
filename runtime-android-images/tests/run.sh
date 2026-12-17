#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
src=Sources/CAndroidImage/AndroidImage.c
inc=Sources/CAndroidImage/include
cc -std=c11 -Wall -Wextra -Werror -pedantic -I "$inc" "$src" tests/test_image.c -o "$build/test"
"$build/test"
cc -std=c11 -g -O1 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-omit-frame-pointer \
    -I "$inc" "$src" tests/test_image.c -o "$build/san"
ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=0}" "$build/san"
