#!/bin/bash
set -euo pipefail
: "${VALIDATION_MODE:?}" "${VALIDATION_UDID:?}" "${VALIDATION_APP:?}" "${VALIDATION_REPORT:?}"
BUNDLE=org.androidruntime.dev
UDID="$VALIDATION_UDID"
APP="$VALIDATION_APP"
OUT="$VALIDATION_REPORT"
mkdir -p "$OUT"
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP"
DATA="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)"
run_one() {
    local mode="$1" polls="$2"
    local target="$DATA/Documents/validation-$mode.txt"
    local serial="$DATA/Documents/validation-$mode-serial.txt"
    rm -f "$target" "$serial"
    xcrun simctl launch --terminate-running-process --stdout="$OUT/$mode-stdout.txt" --stderr="$OUT/$mode-stderr.txt" \
      "$UDID" "$BUNDLE" "--runtime-validation=$mode" | tee "$OUT/$mode-launch.txt"
    for ((i=0;i<polls;i++)); do
        if [ -s "$target" ]; then break; fi
        sleep 2
    done
    [ -s "$target" ] && cp "$target" "$OUT/$mode-results.txt"
    [ -s "$serial" ] && cp "$serial" "$OUT/$mode-serial.txt"
    test -s "$OUT/$mode-results.txt"
    cat "$OUT/$mode-results.txt"
    grep -Fx 'RESULT=0' "$OUT/$mode-results.txt"
    grep -Fx 'PASS: native initialization paused' "$OUT/$mode-results.txt"
    grep -Fx 'PASS: native cleanup and serial drain' "$OUT/$mode-results.txt"
    if [ "$mode" = hold ]; then
      grep -Fx 'PASS: native pause' "$OUT/$mode-results.txt"
      grep -Fx 'PASS: native resume' "$OUT/$mode-results.txt"
    fi
    test -s "$OUT/$mode-serial.txt"
    tr -d '\r' < "$OUT/$mode-serial.txt" > "$OUT/$mode-serial-normalized.txt"
    local marker=RUNTIME_ARM64_TCI_OK
    if [ "$mode" = linux ]; then marker=RUNTIME_LINUX_USERSPACE_OK; fi
    grep -Fx "$marker" "$OUT/$mode-serial-normalized.txt"
    if grep -E 'RUNTIME_ARM64_TCI_FAIL|RUNTIME_LINUX_USERSPACE_FAIL|Kernel panic' "$OUT/$mode-serial-normalized.txt"; then exit 1; fi
    xcrun simctl io "$UDID" screenshot "$OUT/$mode-screen.png" || true
    xcrun simctl terminate "$UDID" "$BUNDLE" || true
}
run_one hold 90
run_one exit 75
if [ "$VALIDATION_MODE" = smoke-linux ]; then run_one linux 120; fi
echo 'PASS: selected simulator validation modes; no Android or physical-device verification' | tee "$OUT/runtime-summary.txt"
