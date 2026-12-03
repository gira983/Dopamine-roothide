# extmod guard

`task->extmod_statistics` is six `int64` counters that XNU increments when
another task looks up this task's port, creates a thread in it, or sets its
thread state (`osfmk/mach/vm_statistics.h`). `task_info(TASK_EXTMOD_INFO)`
(flavor 19) exposes them; the block is 48 bytes after a 16-byte task UUID.
Free Fire's integrity checks read this flavor and treat non-zero counters as
evidence that the process was inspected.

## What this adds

`extmod_guard.c` is a backend-neutral core:

- resolves `proc` (by pid) and `task` through the host's kernel R/W;
- rejects a `task` whose `task->map` is not a valid aligned kernel pointer
  (this catches a shifted `proc_task()`);
- resolves the offset of `extmod_statistics` inside `struct task` for the
  running `kern.osversion`;
- writes exactly 48 zero bytes, reads them back, and retries once;
- re-resolves `proc`/`task` and re-zeroes from a 5 Hz watchdog.

`eg_dswunity.m` wires the core to `kexploit_opa334`/`kutils`
(`kreadbuf`/`kwritebuf`, `proc_find`, `proc_task`, `off_proc_p_pid`,
`off_task_map`). `DSWExtmodGuard` is the Objective-C wrapper used by
`DarkSwordMemoryProvider`.

## Offset resolution

The layout of `struct vm_extmod_statistics` is fixed (48 bytes); only its
offset in `struct task` changes per kernel build. The core trusts, in order:

1. `Documents/extmod_offsets.txt`, keyed by `kern.osversion`, verified live;
2. the pinned table (`20G75 -> 0x438`, a hint taken from the device log);
3. runtime discovery: bump our own `task_for_pid_caller_count` (via
   `task_for_pid` on another pid, or a spawned copy), read the six counters
   through `TASK_EXTMOD_INFO`, scan the self `struct task` for the matching
   48-byte block, and intersect at least two independent bumps.

If discovery cannot run, the core returns `EG_E_NO_OFFSET` and writes
nothing. There is **no** numeric fallback. The removed in-provider code used
`0x438` for every build; that is a 20G75 (iOS 16.6) value and is a 48-byte
write into an unrelated field on 17-26.

## Verification status

- XNU field order/size and flavor 19 checked against
  `apple-oss-distributions/xnu` headers.
- Backend symbols checked against this branch's `kutils.h`, `krw.h`,
  `offsets.h`, `libjailbreak/primitives.h`, and `kernel.h`.
- Host test suite compiled and run with `zig cc ... -Werror`
  (`../extmod-tests`), 20 checks, 0 failures.
- Not verified: no iOS build or device run here. The resolver depends on
  `task_for_pid` succeeding from the host app (entitlement-dependent). If it
  does not, the guard logs `attach failed ... EG_E_NO_OFFSET` and leaves the
  counters alone.
