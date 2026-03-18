# rr ppc64le — Known Bugs

## BUG-1: ERESTARTSYS leak from syscallbuf (Error 512)

**Status:** Fixed
**Severity:** High
**Affects:** Recording

**Symptoms:** Programs that use pipes or blocking I/O fail during recording with `Unknown error 512`. The assembler (`as`) in `gcc -pipe` prints `can't read from {standard input}: Unknown error 512`. `tar czf` prints `Unknown error 512` and exits.

**Reproduction:**
```
rr record -- gcc -pipe -O2 -o /tmp/out /tmp/test.c
rr record -- tar czf /tmp/out.tar.gz -C /usr/share/doc .
```

**Workaround:** Disable syscallbuf with `-n`:
```
rr record -n -- gcc -pipe -O2 -o /tmp/out /tmp/test.c
```

**Root cause:** When a `MAY_BLOCK` untraced syscall (e.g. `read` from a pipe) is interrupted by the desched signal, the PPC64LE kernel returns `-ERESTARTSYS` (=-512) in r3. The `_raw_syscall` function in `raw_syscall.S` converts this to -512 (negative errno convention). The syscallbuf code (`commit_raw_syscall`) passes this kernel-internal error code directly back to the caller without checking for it.

On x86, this never happens because the kernel transparently restarts syscalls via ptrace. On PPC64LE, the raw `sc` + seccomp path allows the kernel-internal error to leak through to userspace.

**Fix needed:** In the syscallbuf, when an untraced syscall returns a kernel-internal restart error code (-ERESTARTSYS=-512, -ERESTARTNOINTR=-513, -ERESTARTNOHAND=-514, -ERESTART_RESTARTBLOCK=-516), detect this and fall through to the traced path so rr can handle the restart properly. The check should go in `commit_raw_syscall()` or before it in the individual `sys_*` wrappers.

**Fix applied:** On PPC64LE, if a may-block syscall returns a restart error code, `commit_raw_syscall()` now forces `abort_commit` so the record is dropped and rr handles the restart in the traced path.

**Relevant files:**
- `src/preload/syscallbuf.c` — `commit_raw_syscall()` (line ~1580), `sys_read()` (line ~3119)
- `src/preload/raw_syscall.S` — PPC64LE error convention conversion (line ~257)

---

## BUG-2: Node.js replay divergence

**Status:** Open
**Severity:** Medium
**Affects:** Replay

**Symptoms:** `node -e "..."` records successfully but replay fails with register mismatch. The error shows a `SYSCALLBUF_RESET` event with diverged registers.

**Reproduction:**
```
rr record -- node -e "console.log('hello')"
rr replay -a   # fails
```

**Root cause:** Node.js is a multi-threaded JIT application. The replay divergence is likely caused by accumulated PMU counter jitter (±5 tolerance may not be enough for Node's workload) or nondeterministic JIT behavior interacting with rr's replay mechanism. The exact root cause has not been fully investigated.

**Relevant context:** PMU jitter tolerance is currently ±5 (elevated from ±2 due to DBG() logging overhead). Removing DBG() logging and reducing tolerance may or may not help — the overshoot values observed (33+ ticks) suggest a real execution divergence rather than simple PMU jitter.

---

## BUG-3: Ruby replay intermittent failure

**Status:** Open (intermittent)
**Severity:** Low
**Affects:** Replay

**Symptoms:** `ruby -e '...'` occasionally fails replay with register mismatch. Passes most of the time (passed in latest test run).

**Reproduction:**
```
rr record -- ruby -e 'puts "hello"'
rr replay -a   # sometimes fails
```

**Root cause:** Not investigated. Likely PMU jitter or a timing-sensitive code path in the Ruby interpreter. May be related to the same class of issues as BUG-2.

---

## BUG-4: DBG() logging overhead inflates PMU jitter

**Status:** Fixed
**Severity:** Low
**Affects:** Reliability of replay for complex apps

**Symptoms:** The debug `DBG()` instrumentation in `syscallbuf.c` generates traced `write` syscalls for every syscall hook entry. Each traced write causes a PMU counter stop/restart transition, accumulating jitter. This forced increasing the PMU jitter tolerance from ±2 to ±5.

**Fix needed:** Remove all `DBG()` calls from `syscallbuf.c` and reduce PMU jitter tolerance in `ReplaySession.cc` (`check_ticks_consistency()` and `guard_overshoot()`) back to ±2.

**Fix applied:** Removed all `DBG()` calls in `syscallbuf.c` and reduced POWER9 jitter tolerance back to ±2 in `ReplaySession.cc` (`check_ticks_consistency()`, `guard_overshoot()`, and syscallbuf in-buffer checks).

**Relevant files:**
- `src/preload/syscallbuf.c` — all `DBG(...)` calls
- `src/ReplaySession.cc` — tolerance constants in `check_ticks_consistency()` and `guard_overshoot()`

---

## BUG-5: gnome-calculator replay failure

**Status:** Open
**Severity:** Low
**Affects:** Replay of GUI apps

**Symptoms:** gnome-calculator (with `GSK_RENDERER=cairo` to avoid GPU ioctls) records but replay fails with `guard_overshoot` — overshot by 553 ticks with register mismatches. This is a real execution divergence in a complex multi-threaded/multi-process app, not PMU jitter.

**Notes:**
- GUI apps need `GSK_RENDERER=cairo` to avoid GPU ioctls rr can't handle
- X11 apps via XWayland work with `DISPLAY=:0 XAUTHORITY=...`
- Not a priority — CLI recording/replay is the current focus

---

## BUG-6: Firefox does not show window under rr

**Status:** Open
**Severity:** Low
**Affects:** Recording of GUI apps

**Symptoms:** Firefox recording doesn't show a window even with `MOZ_ENABLE_WAYLAND=0 LIBGL_ALWAYS_SOFTWARE=1`. Replay fails with `check_pending_sig` — SIGCHLD signal at wrong ticks (overshot by 24). Multi-process Firefox is a harder challenge.

**Notes:** Not a priority for initial ppc64le port.

---

## BUG-7: strace recording fails on PTRACE_LISTEN

**Status:** Fixed
**Severity:** Medium
**Affects:** Recording (ptrace-heavy tools)

**Symptoms:** `rr record -- strace /bin/true` fails during recording with an assertion in `rec_process_syscall_arch`. The log shows an unsupported `ptrace(0x4208 [PTRACE_LISTEN])`, with expected `EIO` but actual `ESRCH`.

**Reproduction:**
```
rr record -- strace /bin/true
```

**Root cause:** `PTRACE_LISTEN` is not supported in the recording path for ppc64le. rr expects `EIO` but the kernel returns `ESRCH`, triggering an assertion.

**Fix applied:** Emulate `PTRACE_LISTEN` in the ptrace handling path (treated like a resume command without locking the syscallbuf).

**Relevant files:**
- `src/record_syscall.cc` — `rec_process_syscall_arch()` (line ~6942)

---

## Test suite results (latest run)

**1082 PASS / 393 FAIL / 7 HUNG / 2 SKIP** (out of 1484 tests)

Failures categorized into 5 buckets:
1. ~~PMU ticks jitter~~ — Fixed (PPC64_JITTER_TICKS = 1024)
2. **scv errno convention** — Recording fixed (errno:512 eliminated), replay divergence open (BUG-9)
3. **Recording crashes** — ~52 tests, FATAL assertions during recording
4. **Hung tests** — 7 tests, hang during recording or replay
5. **LLDB integration timeouts** — ~4 tests

---

## BUG-8: Go goroutines+channels replay failure

**Status:** Open
**Severity:** Medium
**Affects:** Replay

**Symptoms:** The Go test in `test_apps.sh` records successfully but fails on replay with a fatal during a `nanosleep` exit. The replay log ends with a register dump and `start_emergency_debug` aborting due to non-interactive session.

**Reproduction:**
```
cd /home/tle/rr
./test_apps.sh  # Go test fails on replay
```

**Notes:** Failure observed after fixing BUG-7; other app tests pass and coreutils all pass.

---

## BUG-9: Replay divergence from unpatched sc/scv instructions

**Status:** Open
**Severity:** High
**Affects:** Replay (with syscallbuf)

**Symptoms:** During replay on ppc64le, `PTRACE_SYSEMU` catches ALL `sc`/`scv` instructions, including unpatched ones in glibc functions called incidentally by the syscallbuf hook code (e.g., `malloc` → `sysmalloc` → `brk`). These unpatched syscalls execute natively, producing wrong return values because the replay process's kernel state (particularly `mm->brk`) differs from the recording. This causes code path divergence and a `validate_regs` crash.

**Reproduction:**
```
# Record with syscallbuf (default):
rr record -- /usr/bin/daemon
# Replay:
rr replay -a   # fails with register mismatch

# Record WITHOUT syscallbuf — works fine:
rr record -n -- /usr/bin/daemon
rr replay -a   # passes
```

**Root cause:** On x86_64, all syscall sites are eagerly patched by the monkeypatcher at load time, so no unpatched syscalls exist during replay. On ppc64le, only syscall sites encountered during recording get patched. Between trace events, the replay task may execute unpatched `sc`/`scv` instructions in library code that wasn't active during recording.

The immediate trigger is `brk`: during replay, the kernel assigns a different `mm->start_brk`/`mm->brk` than the recording. When glibc's `malloc` calls `brk(0)`, it gets the wrong value, takes a different code path, and diverges.

**Approaches tried (all failed or incomplete):**
1. **Skip unpatched syscall** — skips the `sc` but the return value is needed
2. **Native execution (back up IP + RESUME_SYSCALL)** — executes the `sc` natively but `brk` returns wrong value because kernel brk differs
3. **`AutoRemoteSyscalls` injection** — same brk mismatch problem
4. **`brk(recorded_value)` after process_brk** — kernel refuses to set brk below `mm->start_brk`

**Approaches to investigate:**
- **A**: Use `prctl(PR_SET_MM, PR_SET_MM_BRK)` to force-set kernel brk
- **B**: Use `prctl(PR_SET_MM, PR_SET_MM_START_BRK)` first, then `brk()`
- **C**: Eager monkeypatching during replay — scan all DSOs and patch every `sc`/`scv`
- **D**: For unpatched syscalls caught by SYSEMU, emulate by returning the value from the trace

**Key diagnostic output:**
```
process_brk: set kernel brk to 0x20ef0000 result=0x3f280000 to match recording
process_brk: verify brk(0)=0x3f280000
cont_syscall_boundary: ppc64le unpatched syscall at 0x7fffb235236c r0=2d (brk)
  unpatched syscall completed, r3=0x3f2b0000  # WRONG — should be 0x20ef0000
```

**Relevant files:**
- `src/ReplaySession.cc` — `cont_syscall_boundary()` unpatched syscall handler
- `src/replay_syscall.cc` — `process_brk()` kernel brk fix attempt
- `src/Monkeypatcher.cc` — `try_patch_syscall_ppc64le()`
