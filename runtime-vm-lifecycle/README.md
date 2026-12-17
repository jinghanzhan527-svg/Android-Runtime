# Runtime VM lifecycle · v0.0.41

One launch/session, one dedicated native owner thread. Integrates with the
v0.0.40 prepared VM configuration and the v0.0.39 disk lease.

## Status

- Portable C implementation: serialized snapshots, pending command, worker
  ownership, backend error rollback, explicit shutdown/force distinction,
  cleanup state and final status.
- Local Linux tests use a mock backend, including 30 concurrent-command
  sessions, 300 pause/resume cycles, guest/forced exits, backend failures,
  cleanup ordering and ASan/UBSan. These do not execute QEMU.
- Swift facade is supplied as source; Swift/iPad simulator/device build pending.
- Optional real QEMU adapter source targets the exact QEMU 10.2.0 build from
  commit 698104725efad4b29079d857dfdebbd804e34c99 (v0.0.35 artifact run
  49991070114). It is not in the standalone Swift package target because
  the original QEMU build headers and Apple framework are needed.
  Its compile/link/runtime integration has NOT been verified.

## Lifecycle contract

    idle -> starting -> paused -> resuming -> running
                                   ^           |
                                   |--pausing--|
    running -> shutdown_pending -> cleaning -> stopped
    paused/running/shutdown_pending -> force_pending -> stopping -> cleaning
    initialization/backend failure -> failed

A graceful powerdown only requests guest shutdown (running guest required);
the guest may ignore it indefinitely. Never automatically escalate to force.
Force-stop is a distinct explicit user action and can lose guest data.
While one control is queued/in-flight, competing control requests return
EBUSY; a subsequent force request can be accepted after a shutdown request
has been delivered. During starting/cleaning, requests are rejected.
A snapshot's paused state describes a non-running QEMU machine; it does not
distinguish every QEMU internal run-state. Backend command failures set
lastError and restore the prior stable state; observation can then correct
the state. Poll snapshots from the UI; revision increases on state/ack change.

A prepared launch must live until the backend exits and native thread joins.
The Swift queue retains it across that interval. Callers should not retain
a prepared launch longer than needed if they want its disk lease released.

## Integration (deferred until an authorized build)

Build integration/RuntimeQEMUAdapter.c using the QEMU pinned source tree,
generated headers, TCI configuration, and linked RuntimeQEMU framework.
Expose rvl_qemu_backend from that adapter to the app's bridging header;
import RuntimeVMLifecycle. The Swift package itself has no dependency on
unresolved QEMU-private symbols.

    let session = try RuntimeVMSession()
    try session.start(preparedLaunch, backend: rvl_qemu_backend)
    // Wait for status.state to become paused, then:
    try session.request(.resume)

The original v0.0.35 probe and this adapter must never initialize QEMU
in the same app process. The adapter consumes its own process-wide init gate;
a second launch requires a fresh app process. QEMU private symbols and
generated headers must match; prefer recompiling the adapter in the original
QEMU build environment rather than manually declaring private ABI layouts.
Fatal errors inside qemu_init (abort/exit) may still terminate the entire
app; an in-process wrapper cannot guarantee crash isolation.

Run local tests: sh runtime-vm-lifecycle/tests/run.sh
The new workflow is manual only and was not dispatched.
