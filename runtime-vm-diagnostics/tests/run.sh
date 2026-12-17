#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
src=Sources/CRuntimeDiagnostics/RuntimeDiagnostics.c
inc=Sources/CRuntimeDiagnostics/include
cc -std=c11 -Wall -Wextra -Werror -pedantic -I "$inc" "$src" tests/test_diagnostics.c -o "$build/test"
"$build/test"
cc -std=c11 -g -O1 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-omit-frame-pointer \
    -I "$inc" "$src" tests/test_diagnostics.c -o "$build/sanitized"
ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=0}" "$build/sanitized"
