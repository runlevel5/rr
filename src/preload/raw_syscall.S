#if defined(__i386__)
        .text
        .globl _raw_syscall
        .hidden _raw_syscall
        .type _raw_syscall, @function
_raw_syscall:     /* syscallno = 4(%esp) */
        .cfi_startproc
        pushl %ebx        /* syscallno = 8(%esp) */
        .cfi_adjust_cfa_offset 4
        .cfi_rel_offset %ebx, 0
        pushl %esi        /* syscallno = 12(%esp) */
        .cfi_adjust_cfa_offset 4
        .cfi_rel_offset %esi, 0
        pushl %edi        /* syscallno = 16(%esp) */
        .cfi_adjust_cfa_offset 4
        .cfi_rel_offset %edi, 0
        pushl %ebp        /* syscallno = 20(%esp) */
        .cfi_adjust_cfa_offset 4
        .cfi_rel_offset %ebp, 0

        movl 20(%esp), %eax /* %eax = syscallno */
        movl 24(%esp), %ebx /* %ebx = a0 */
        movl 28(%esp), %ecx /* %ecx = a1 */
        movl 32(%esp), %edx /* %edx = a2 */
        movl 36(%esp), %esi /* %esi = a3 */
        movl 40(%esp), %edi /* %edi = a4 */
        movl 44(%esp), %ebp /* %ebp = a5 */

        pushl 56(%esp)
        .cfi_adjust_cfa_offset 4
        pushl 56(%esp)
        .cfi_adjust_cfa_offset 4

        call *56(%esp)

        addl $8,%esp
        .cfi_adjust_cfa_offset -8
        popl %ebp
        .cfi_adjust_cfa_offset -4
        .cfi_restore %ebp
        popl %edi
        .cfi_adjust_cfa_offset -4
        .cfi_restore %edi
        popl %esi
        .cfi_adjust_cfa_offset -4
        .cfi_restore %esi
        popl %ebx
        .cfi_adjust_cfa_offset -4
        .cfi_restore %ebx
        ret
        .cfi_endproc
        .size _raw_syscall, . - _raw_syscall

#elif defined(__x86_64__)
        .text
        .globl _raw_syscall
        .hidden _raw_syscall
        .type _raw_syscall, @function
_raw_syscall:
        .cfi_startproc
        /* Incoming args are in %rdi, %rsi, %rdx, %rcx, %r8, %r9, and 8(%rsp).
	       Syscall arguments are %rdi, %rsi, %rdx, %r10, %r8, %r9. */
        movq %rdi, %rax         /* syscall number */
        movq %rsi, %rdi         /* first syscall arg */
        movq %rdx, %rsi         /* second syscall arg */
        movq %rcx, %rdx         /* third syscall arg */
        movq %r8, %r10          /* fourth syscall arg */
        movq %r9, %r8           /* fifth syscall arg */
        movq 8(%rsp), %r9       /* sixth syscall arg */

        pushq 32(%rsp)
        .cfi_adjust_cfa_offset 8
        pushq 32(%rsp)
        .cfi_adjust_cfa_offset 8

        /* During a system call the kernel makes some user-space-visible
           register changes:
           a) on entry, %r11 is set to %rflags
           b) %rcx is sometimes set to -1 (perhaps because of something rr does)
           c) on entry or exit, some flags are sometimes changed
           Also, during replay we may perform single-stepping which can set
           TF (trace flag). We need to hide this.

           fixup_syscall_registers is responsible for fixing up registers
           to hide these effects when we get a ptrace trap from system calls
           in the kernel: it clears TF from %r11, forces %rcx to -1, and sets
           flags to fixed values (ZF+PF+IF+reserved, same as for "xor reg,reg").
           Task::canonicalize_and_set_regs is responsible for fixing up registers
           when we emulate a system call that was traced during recording (by
           running to a breakpoint at that system call). It does the above
           effects after setting %r11 to %rflags.

           For untraced system calls there is no trap to rr during recording or
           replay, so we must handle these issues here. We do not need
           untraced system calls to behave exactly the same as traced
           system calls, since whether a given system call was traced or not is
           the same whether recording or replaying, but it's a good idea to
           make them as similar as possible. We do need register values
           to be perfectly consistent at every instruction in every replay
           whether or not singlestepping is used (because a ReplayTimeline::mark
           might be created at any point). During replay, untraced syscall
           instructions are replaced with "xor %eax,%eax".

           The following code is harmless for traced syscalls (and needs to be,
           because traced syscalls go through here too).
         */

        /* Set %r11 and %rcx to the values we expect them to have after the
           system call.
           Set flags to ZF+PF+IF+reserved (0x246) first. This simplifies
           everything.
           This all has to be independent of TF being set at any point during
           replay! But the way we're doing it here, it's trivial.
         */
        xor %ecx,%ecx
        /* At this point, flags are 0x246 + possibly TF. */
        movq $0x246,%r11
        movq $-1,%rcx

        callq *32(%rsp)

        /* At this point, during recording we don't trust the kernel to have
           restored flags correctly. It probably doesn't matter, but fix it
           anyway. */
        xor %ecx,%ecx
        /* At this point, the high 32 bits of %rcx are unknown. Fix that by
           setting to -1 to match traced syscalls. */
        movq $-1,%rcx
        /* At this point, %r11 is always 0x246 during replay and during
           recording (because TF is never set during recording). Nothing to
           fix in %r11. */

        addq $16,%rsp
        .cfi_adjust_cfa_offset -16
        ret
        .cfi_endproc
        .size _raw_syscall, . - _raw_syscall

#elif defined(__aarch64__)
        .text
        .globl _raw_syscall
        .hidden _raw_syscall
        .type _raw_syscall, @function
_raw_syscall:
        .cfi_startproc
        // The two stack arguments needs to be at sp + 8 and sp + 16
        // but they are currently at sp and sp + 8.
        // Since sp needs to be 16 bytes aligned we need to load and push them again.
        str x30, [sp, -32]!
        .cfi_def_cfa_offset 32
        .cfi_offset x30, -32
        ldp x8, x30, [sp, 32]
        stp x8, x30, [sp, 8]
        mov x8,x0
        mov x0,x1
        mov x1,x2
        mov x2,x3
        mov x3,x4
        mov x4,x5
        mov x5,x6
        blr x7
        ldr x30, [sp], 32
        .cfi_def_cfa_offset 0
        .cfi_restore x30
        ret
        .cfi_endproc
        .size _raw_syscall, . - _raw_syscall
#elif defined(__powerpc64__)
        .text
        .globl _raw_syscall
        .hidden _raw_syscall
        .type _raw_syscall, @function
_raw_syscall:
        .cfi_startproc
        /* ELFv2 ABI: r3=syscallno, r4=a0, r5=a1, r6=a2, r7=a3, r8=a4,
           r9=a5, r10=syscall_instruction.
           stack_param_1 and stack_param_2 are at sp+offset in the caller frame.
           PPC64LE syscall convention: r0=syscallno, r3-r8=args, r3=return.
           We need to call through syscall_instruction (a function pointer). */

        /* Save LR and r2 (TOC pointer) on the stack.
           ELFv2 ABI: caller owns the save area at sp+0..sp+31.
           LR save slot is at sp+16, TOC save slot is at sp+24. */
        mflr    0
        std     0, 16(1)
        .cfi_offset lr, 16
        std     2, 24(1)

        /* Save stack_param_1 and stack_param_2 for after the call.
           Per ELFv2 ABI, params 9 and 10 are at caller's
           sp+96 and sp+104 (parameter save area slots 9,10 relative
           to our caller's sp, which is our current sp before we create a frame).
           Actually in ELFv2, the parameter save area starts at sp+32 of the
           CALLER's frame. Parameters 1-8 are in r3-r10, parameter 9 is at
           caller_sp+32+8*8 = caller_sp+96, parameter 10 at caller_sp+104.
           But our sp IS the caller's sp (we haven't created our own frame yet). */

        /* Create our stack frame. We need space for:
           - Backchain (8 bytes at sp+0)
           - CR save (8 bytes at sp+8)
           - LR save (8 bytes at sp+16) - in caller's frame
           - TOC save (8 bytes at sp+24) - in caller's frame
           - Parameter save area for callee (8*8=64 bytes at sp+32)
           - Local storage for stack_param_1/2 (16 bytes)
           Minimum frame = 32 + 64 = 96, plus 16 for locals = 112.
           Must be 16-byte aligned = 112. */
        stdu    1, -112(1)
        .cfi_def_cfa_offset 112

        /* Load stack_param_1 and stack_param_2 from caller's frame.
           Caller's sp is at sp+112 (our backchain).
           stack_param_1 is at caller_sp+96 = sp+112+96 = sp+208.
           stack_param_2 is at caller_sp+104 = sp+112+104 = sp+216.
           Actually - ELFv2 parameter save area: the CALLING function's
           frame has the save area. Our caller allocates enough space for
           all the args it passes to us. So params 9,10 are at offsets
           relative to the caller's SP: 32 + (9-1)*8 = 96, 32 + (10-1)*8 = 104.
           Since we did stdu 1,-112(1), caller's sp = our sp + 112.
           So stack_param_1 = *(sp + 112 + 96) = *(sp + 208)
           stack_param_2 = *(sp + 112 + 104) = *(sp + 216). */

        /* Store stack_param_1 and stack_param_2 into OUR parameter save area
           for the callee (the syscall_instruction function).
           Callee's parameter save area starts at our sp+32.
           stack_param_1 goes to sp+32 (slot 1), stack_param_2 to sp+40 (slot 2). */
        ld      11, 208(1)      /* r11 = stack_param_1 */
        std     11, 32(1)       /* store to our param save area slot 1 */
        ld      11, 216(1)      /* r11 = stack_param_2 */
        std     11, 40(1)       /* store to our param save area slot 2 */

        /* Save syscall_instruction pointer (r10) to r12.
           ELFv2 ABI requires r12 = function entry point for indirect calls. */
        mr      12, 10

        /* Rearrange registers for PPC64LE syscall convention:
           r0  = syscallno (was r3)
           r3  = a0 (was r4)
           r4  = a1 (was r5)
           r5  = a2 (was r6)
           r6  = a3 (was r7)
           r7  = a4 (was r8)
           r8  = a5 (was r9)
           Must be careful about ordering to avoid clobbering. */
        mr      0, 3            /* r0 = syscallno */
        mr      3, 4            /* r3 = a0 */
        mr      4, 5            /* r4 = a1 */
        mr      5, 6            /* r5 = a2 */
        mr      6, 7            /* r6 = a3 */
        mr      7, 8            /* r7 = a4 */
        mr      8, 9            /* r8 = a5 */

        /* Call the syscall instruction function.
           ELFv2: use mtctr + bctrl for indirect calls. */
        mtctr   12
        bctrl

        /* PPC64LE sc error convention:
           CR0.SO = 1 on error, r3 = positive errno.
           Linux convention: r3 = negative errno on error.
           We must convert here because the C code expects Linux convention.

           For UNTRACED syscalls: the kernel returns via sc convention
           (CR0.SO set, r3 = positive errno). We convert to Linux convention
           by negating r3.

           For TRACED syscalls: rr's canonicalize_regs() has already
           converted to Linux convention (r3 = negative errno, CR0.SO cleared)
           before the tracee resumes. So CR0.SO will be clear and we skip
           the negation, returning the already-negative r3 as-is.

           ERESTARTSYS and other kernel restart codes are handled by rr
           at the recording level (RecordSession.cc), not here. The x86
           _raw_syscall similarly has no restart retry logic. */

        bf      3, .Lno_error

        /* Error path: CR0.SO set, r3 = positive errno.
           Convert to Linux convention (negate r3). */
        neg     3, 3

.Lno_error:
        /* Restore TOC pointer (may have been clobbered by inter-module call) */
        ld      2, 112+24(1)    /* TOC save slot in caller's frame */

        /* Restore stack and LR */
        addi    1, 1, 112
        .cfi_def_cfa_offset 0
        ld      0, 16(1)
        mtlr    0
        .cfi_restore lr

        /* Return value is in r3 (Linux convention: negative on error) */
        blr

        .cfi_endproc
        .size _raw_syscall, . - _raw_syscall

#else
#error unknown CPU architecture
#endif /* __i386__/__x86_64__/__aarch64__/__powerpc64__ */
        .global _syscallbuf_code_end
        .hidden _syscallbuf_code_end
_syscallbuf_code_end:

        .section .note.GNU-stack,"",@progbits
        .previous
