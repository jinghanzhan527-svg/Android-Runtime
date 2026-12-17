#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
src=Sources/CRuntimeDisplay
cc -std=c11 -Wall -Wextra -Werror -pthread -I "$src/include" "$src/RuntimeDisplay.c" tests/test_display.c -o "$build/test"
"$build/test"
cc -std=c11 -O1 -g -Wall -Wextra -Werror -pthread -fsanitize=address,undefined -fno-omit-frame-pointer \
    -I "$src/include" "$src/RuntimeDisplay.c" tests/test_display.c -o "$build/san"
ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=0}" "$build/san"
