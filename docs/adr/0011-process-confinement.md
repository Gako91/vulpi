# ADR 0011: OS-Level Process Confinement & App Sandbox Strategy

- Status: Accepted
- Date: 2026-12-12

## Context

Desktop apps running helper binaries or untrusted workloads need OS-level
process confinement beyond language-level IPC checks. Without kernel
enforcement, a spawned worker or compromised child process can inspect
unrelated files, touch cloud metadata endpoints (`169.254.169.254`), inherit
parent file descriptors, or survive parent exit as an orphaned process tree.

## Decision

Introduce `vulpi.plugins.confinement` with capability discovery
(`confinement.capabilities()`) and fail-closed `ConfinementPolicy`:

1. **Linux**:
   - **Landlock LSM**: Probe ABI version via `LANDLOCK_CREATE_RULESET_VERSION`
     using ABI-sized structs (`8` / `16` / `24` bytes across ABI v1–v6+) to
     restrict filesystem hierarchies (`FS_*`), outbound TCP ports (`ABI >= 4`),
     and cross-domain IPC/signals (`ABI >= 6`).
   - **Seccomp-BPF**: Generate architecture-verified BPF filters blocking
     `ptrace`, `process_vm_readv`/`writev`, kernel module/mount syscalls, and
     raw (`AF_PACKET`) or IP sockets when `allow_network == false`.
   - **Process tree & descriptors**: `setpgid(0, 0)` + `killpg(..., SIGKILL)`,
     `close_range(3, ~0U, 0)` (with `/proc/self/fd` fallback on `ENOSYS`),
     and non-root-clamped `setrlimit` caps (`RLIMIT_AS`, `NOFILE`, `NPROC`,
     `CPU`).

2. **macOS**:
   - Generate fail-closed Seatbelt (SBPL) profiles (`(version 1) (deny default)`)
     wrapped via `/usr/bin/sandbox-exec`, enforce `FD_CLOEXEC` across `>= 3`,
     isolate process groups (`setpgid`/`killpg`), and clamp `setrlimit`.
   - **App Sandbox migration path**: For Mac App Store builds where Apple
     restricts `sandbox-exec`, entitlements in `vulpi.config.json` map to
     App Sandbox (`com.apple.security.app-sandbox`) + XPC helper targets.

3. **Windows**:
   - Bind workers to Win32 Job Objects configured with
     `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`, memory caps, and active-process
     caps, paired with restricted tokens and optional AppContainer SIDs.

4. **Fail-Closed Rule**:
   - When `ConfinementPolicy.mandatory` is `true`, `apply_current_process`
     returns an error if any requested kernel primitive cannot be applied.
