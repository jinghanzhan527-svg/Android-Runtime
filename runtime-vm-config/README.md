# RuntimeVMConfig v0.0.40

A local Swift package with portable C validation and QEMU argument assembly.
It depends on the neighboring runtime-storage package (v0.0.39). No QEMU
launch, RAM allocation, guest networking, UI, firmware, or Android boot is
implemented here. No Actions workflow runs automatically.

- Profiles are versioned JSON documents with a UUID and optimistic revision.
  Create does not overwrite. Updates require the last-read revision. Use one
  profile-store actor per app-owned directory; this is not a multiprocess
  transaction service.
- CPU choices: Cortex-A57 or experimental max. 1–4 virtual CPUs; 128–4096 MiB
  (64 MiB increments), at least 256 MiB for Linux mode. These are configuration
  limits rather than physical-device feasibility claims. The known probe
  shapes are A57, one vCPU, 128 MiB ELF or 512 MiB Linux.
- Only direct ELF or Linux+initramfs boot. No arbitrary guest/host options.
  Fixed TCI/TCG single-thread arguments, no JIT/HVF/KVM, networking or display,
  initially paused. Linux command line includes debug-oriented nokaslr;
  this is a development configuration, not a production security claim.
- Boot assets resolve UUIDs inside the app's private asset directory
  (.elf, .Image, .cpio.gz), not unchecked paths from JSON. Asset check confirms
  a regular nonempty file within size bounds, not authenticity or bootability.
- Optional QCOW2 disk is resolved via RuntimeDiskStore and held by a lease
  for the prepared launch's lifetime. The C argument vector owns each string
  separately; safe to free after QEMU has changed argv ordering and cleaned up.
  Use the existing native pthread path for eventual execution.
- Do not release VMPreparedLaunch until QEMU cleanup returns. No in-process
  restartability is asserted. Boot asset import, app lifecycle, graphical I/O,
  ext4/Android, and physical iPad testing are future work.

QEMU options and ARM virt reference:
https://www.qemu.org/docs/master/system/invocation.html
https://www.qemu.org/docs/master/system/arm/virt.html

Local: compile tests/test_vm_config.c together with CRuntimeVMConfig using
cc -std=c11 -Wall -Wextra -Werror and run the result. Swift package tests are
included but require a Swift toolchain; the optional manual Linux job can run
them. No macOS runner is used by this workflow.
