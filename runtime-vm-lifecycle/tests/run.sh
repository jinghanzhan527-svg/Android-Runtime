#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
cc -std=c11 -Wall -Wextra -Werror -pedantic -pthread \
    -I Sources/CRuntimeVMLifecycle/include Sources/CRuntimeVMLifecycle/RuntimeVMLifecycle.c \
    tests/test_lifecycle.c -o "$build/test"
"$build/test"
cc -std=c11 -g -O1 -Wall -Wextra -Werror -pthread -fsanitize=address,undefined \
    -fno-omit-frame-pointer -I Sources/CRuntimeVMLifecycle/include \
    Sources/CRuntimeVMLifecycle/RuntimeVMLifecycle.c tests/test_lifecycle.c -o "$build/sanitized"
ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=0}" "$build/sanitized"
