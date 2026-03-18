# PPC64LE Support for rr — Porting Plan

**Target**: PPC64LE (POWER8/9/10, ELFv2 ABI, little-endian only)
**Model**: aarch64 implementation (most recent arch addition, closest pattern)

## Architecture Overview

- 64-bit, fixed 4-byte instructions
- Uses Linux generic syscall table (like aarch64)
- 64KB pages (like aarch64)
- Syscall instruction: `sc` (opcode 0x44000002)
- Syscall convention: r0=syscallno, r3-r8=args, r3=return
- TLS register: r13 (part of GPR set)
- Single-step: MSR[SE] bit (bit 10)

## Phase 1: Core Type System & Build Infrastructure [COMPLETE]

**Goal**: Project recognizes `ppc64le` as a valid architecture and compiles.

### Files Modified:
1. `src/kernel_abi.h` — `SupportedArch` enum, `PPC64LEArch` struct, `RR_ARCH_FUNCTION`, `NativeArch`
2. `src/kernel_abi.cc` — `sc` instruction bytes, `AUDIT_ARCH_PPC64LE`, syscall detection, instruction lengths
3. `src/generate_syscalls.py` — `("PPC64LEArch", "generic")` mapping, template functions
4. `src/rr_trace.capnp` — `ppc64le @3` in `Arch` enum
5. `src/TraceStream.cc` — `to_trace_arch()`, `from_trace_arch()`, ExtraRegisters format
6. `src/ElfReader.cc` — `EM_PPC64` (0x15) detection
7. `CMakeLists.txt` — arch block, BLAKE2 ref dir, GDB XML stubs

### Files Created:
- `third-party/blake2/ref/blake2b.c` — Portable C BLAKE2b (no SIMD)
- `third-party/gdb/power64-core.xml` — Stub GDB register XML
- `third-party/gdb/power64-fpu.xml` — Stub GDB register XML

## Phase 2: Registers & Ptrace [COMPLETE]

### Files Modified:
1. `src/Registers.h` — PPC64LE flags, extend macros to 4-way, register accessors, union member
2. `src/Registers.cc` — `RegisterInfo<PPC64LEArch>`, ptrace get/set, single-step, `emulate_syscall_entry()`
3. `src/ExtraRegisters.cc` — PPC64LE FPR/VMX/VSX format, read/write/compare/print
4. `src/GdbServerRegister.h` — `DREG_PPC_R0` through `DREG_NUM_LINUX_PPC64LE`

## Phase 3: GDB Target Description [COMPLETE]

### Files Modified:
1. `src/TargetDescription.cc` — `ppc64le` GDB arch string, target features
2. `src/GdbServerConnection.cc` — `CPU_PPC64LE` feature flag

### Files Created:
- `third-party/gdb/power64-core.xml` — Full GPR description (r0-r31, nip, msr, ctr, lr, xer, ccr, etc.)
- `third-party/gdb/power64-fpu.xml` — FPR description (f0-f31, fpscr)
- `third-party/gdb/power64-altivec.xml` — VMX/Altivec (vr0-vr31, vscr, vrsave)
- `third-party/gdb/power64-vsx.xml` — VSX upper halves (vs0h-vs31h)

## Phase 4: Assembly & Preload Library [COMPLETE]

### Files Modified:
1. `src/preload/preload_interface.h` — Stub sizes, page size, scratch space
2. `src/preload/raw_syscall.S` — PPC64LE syscall wrapper
3. `src/preload/syscall_hook.S` — PPC64LE trampoline (~200 lines of assembly)
4. `src/preload/rr_page.S` — PPC64LE CALL/NOCALL/TRAP macros
5. `src/preload/rr_vdso.S` — PPC64LE vDSO stubs
6. `src/exec_stub.c` — PPC64LE inline assembly

## Phase 5: Performance Counters [COMPLETE]

### Files Modified:
1. `src/PerfCounters.h` — `CpuMicroarch` entries: POWER8, POWER9, POWER10
2. `src/PerfCounters.cc` — PMU config entries, `#elif __powerpc64__` include

### Files Created:
- `src/PerfCounters_ppc64le.h` — PVR-based CPU detection, PMU event config

### Key PMU Events (to validate):
- `PM_RUN_INST_CMPL` (0x500fa) — completed run instructions
- `PM_BR_TAKEN_CMPL` — completed taken branches
- Determinism under speculation needs empirical validation

## Phase 6: Core Recording & Replay Logic [COMPLETE]

### Files Modified:
1. `src/Task.cc` — Ptrace regset read/write, debug regs (DABR/DAWR), single-step, canonicalize_regs
2. `src/RecordSession.cc` — Syscall entry detection, signal handling, sigframe size, sanitizer ranges
3. `src/RecordTask.cc` — Template specializations
4. `src/ReplaySession.cc` — Syscall restart register fixup
5. `src/record_syscall.cc` — PTRACE_GETREGSET emulation for NT_PPC_VMX/VSX
6. `src/replay_syscall.cc` — Arch-specific dispatches

## Phase 7: Monkeypatching & Syscall Interception [COMPLETE]

### Files Modified:
1. `src/Monkeypatcher.cc` — `encode_immediate_ppc64()`, `encode_extended_jump_ppc64()`,
   `allocate_extended_jump_ppc64()` (within +/-32MB branch range), template specializations

### Key Constraints:
- PPC64LE `b`/`bl` range: +/-32MB (vs +/-128MB on aarch64)
- Must preserve r2 (TOC pointer) across stubs
- ELFv2 ABI function calls may require TOC restoration

## Phase 8: Utility & Support Code [COMPLETE]

### Files Modified:
1. `src/util.cc` / `src/util.h` — `mftb()` inline, special instruction detection (mftb/mfspr TBR), breakpoint handling
2. `src/AddressSpace.cc` — rr_page file name, fake_syscall inline asm, stub sizes
3. `src/AutoRemoteSyscalls.cc` — Disable singlestep fast path, orig_gpr3 handling, lseek
4. `src/kernel_metadata.cc` — PPC64LE-specific syscall name overrides (if any)

## Phase 9: Testing [IN PROGRESS]

### Files Modified:
1. `src/test/util.py` — PPC64LE in `get_exe_arch()`
2. `src/test/util.h` — PPC64LE test macros
3. `src/test/ptrace_util.h` — PPC64LE register access

### Files Created:
- `src/test/ppc64/` — Architecture-specific test cases

## Files NOT Requiring Changes

- `src/fast_forward.cc` — x86-only, existing guards handle PPC64LE
- `src/CPUIDBugDetector.cc` — x86-only, existing guards handle PPC64LE
- `src/assembly_templates.py` — x86-only, PPC64LE uses runtime encoding
- `src/preload/rr_page_instructions.S` — Architecture-independent
- `src/SeccompFilterRewriter.cc` — Works through `RR_ARCH_FUNCTION` dispatch

## Technical Risks & Open Questions

1. **PMU determinism**: ~~Need to identify a deterministic PMU event on POWER8/9/10.~~ RESOLVED — `PM_BR_TAKEN_CMPL` (0x200fa on POWER9/10, 0x10012 on POWER8), skid_size=10000.
2. **Syscall entry detection**: ~~Does PPC64LE kernel set r3 to -ENOSYS on entry?~~ RESOLVED — Yes, kernel sets r3=-ENOSYS on entry.
3. **Register clobbering**: ~~Does PPC64LE kernel clobber registers during syscall/signal?~~ RESOLVED — `CONFIG_INTERRUPT_SANITIZE_REGISTERS=y` zeroes NVGPRs on syscall entry.
4. **DABR/DAWR limits**: POWER8 has 1 watchpoint, POWER9/10 have 1-2. Very limited.
5. **HTM (Transactional Memory)**: POWER8/9 have HTM — source of non-determinism. Not yet addressed.
6. **TOC (r2)**: ~~ELFv2 ABI uses r2 as TOC pointer. Must preserve across monkeypatch stubs.~~ RESOLVED — handled in extended jump stubs.
7. **Branch range**: ~~+/-32MB for b/bl — stub allocation must be within range.~~ RESOLVED — `allocate_extended_jump_ppc64le()` allocates within range.

## Current Status (2026-03-18)

**Test suite: 1082/1484 passing (73%), 393 failing, 7 hung**

### Completed fixes:
- [x] Red zone clobber in syscall_hook.S (stub_scratch_2 + PRELOAD_THREAD_LOCAL_SCRATCH2_SIZE)
- [x] Missing ELFv2 backchain in syscall_hook.S
- [x] Parameter save area overlap (frame 288→352 bytes)
- [x] ERESTARTSYS leak from syscallbuf (6-part fix: canonicalize_regs, syscall_may_restart, retval normalization, set_return_value_from_trace, _raw_syscall simplification, rrcall stack offset)
- [x] PMU ticks jitter tolerance (PPC64_JITTER_TICKS = 1024)
- [x] PTRACE_LISTEN emulation for strace recording

### Open issues (sequential order):
1. **Replay divergence from unpatched sc/scv** (BUG-9) — see BUGS.md
2. Recording crashes (~52 tests) — FATAL assertions
3. Hung tests (7 tests)
4. LLDB integration timeouts (~4 tests)

### Technical risks resolved:
- [x] PMU determinism: PM_BR_TAKEN_CMPL works on POWER9/10
- [x] Syscall entry detection: kernel sets r3 = -ENOSYS on entry
- [x] Register clobbering: CONFIG_INTERRUPT_SANITIZE_REGISTERS=y zeroes NVGPRs
- [x] TOC (r2) preservation: handled in monkeypatch stubs
- [x] Branch range: extended jump stubs within ±32MB

### Technical risks still open:
- [ ] HTM (Transactional Memory): not yet addressed
- [ ] DABR/DAWR watchpoint limits: 1-2 hardware watchpoints only

## TODOs

- [ ] Fix replay divergence from unpatched sc/scv (BUG-9)
- [ ] Add PPC64LE VSX-optimized BLAKE2 implementation in `third-party/blake2/vsx/`
- [ ] Investigate and fix recording crashes (~52 tests)
- [ ] Investigate and fix hung tests (7 tests)
- [ ] Investigate LLDB integration timeouts
