# Runtime diagnostics · v0.0.42

Adds a bounded, incremental guest serial-log reader for the per-launch private
file from v0.0.40 and a Swift actor that combines it with the v0.0.41 VM state.
No QEMU rebuild is necessary for the portable reader tests.

## Status
- C tests and ASan/UBSan pass on local Linux.
- Swift package and Apple app integration are source-only until Swift/Xcode and
  the actual QEMU runtime are available.
- No GitHub Actions runs were dispatched. The workflow is manual only.
- No claim of Android or Linux boot on iPad: boot evidence is taken from actual
  complete serial lines when the app is eventually running.

## Runtime usage

    let diagnostics = try RuntimeDiagnostics(launch: preparedLaunch)
    // Call periodically (e.g. every 250 ms) while observing the VM.
    let snapshot = try await diagnostics.poll(session: session)
    // Render vm.state / vm.lastError / evidence / lines / ioError.
    // After stopped/failed, keep polling until finished == true,
    // or report ioError separately if the serial file is unavailable.

The actor reads no more than 64 KiB per poll and retains 256 recent lines
(max 2 KiB raw bytes each, plus metadata). It preserves split lines across
polls, strips a trailing CR, flags partial/oversized lines, and rejects
symlinks, nonregular files, and replacement inodes. A detected same-inode
shrink discards stale history/evidence and increments generation and
discontinuity counters. An immediate truncate-and-regrow beyond the old
offset between polls may be undetectable; the per-launch file must not be
externally rotated or rewritten while active.

Progress is evidence rather than a synthetic percentage. Exact complete
markers from the existing probes are recognized:
- RUNTIME_ARM64_TCI_OK / FAIL
- RUNTIME_LINUX_USERSPACE_OK / FAIL
- RUNTIME_DISK_WRITE_OK / FAIL

A conventional kernel-panic text is recorded separately. The reserved
RUNTIME_ANDROID_BOOT_COMPLETED marker is for future instrumentation; no
current guest generates it, and even an observed marker is not independent
proof of Android readiness. Do not imply boot success from the VM running
state or from a fragment/oversized line. Guest text is not trusted.
The Swift facade replaces invalid UTF-8 and control/format characters
before display. Errors before serial output are available from the
lifecycle snapshot (including backend failures), not invented guest logs.

A 64 MiB file-size warning alerts the app to excessive output. This version
bounds reader memory and read work, not the QEMU file backend's disk usage;
do not truncate a live QEMU log. A later bounded logging backend or
operator-driven shutdown/cleanup is needed for a hard on-disk limit.
Do not automatically force-stop a VM in response to a log marker or warning.

Test locally: sh runtime-vm-diagnostics/tests/run.sh
