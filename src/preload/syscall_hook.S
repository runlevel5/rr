#if defined(__aarch64__) || defined(__powerpc64__)
        .set preload_thread_locals,0x70010000
#else
        .set preload_thread_locals,0x70001000
#endif

        .global _syscallbuf_code_start
        .hidden _syscallbuf_code_start

        .global _syscallbuf_final_exit_instruction
        .hidden _syscallbuf_final_exit_instruction
        .type _syscallbuf_final_exit_instruction, @function

#define DW_OP_CONST4U(val)                      \
        0x0c, /* DW_OP_const4u */               \
        /* Individually place bytes */          \
        (val) & 0xFF,                           \
        ((val) & (0xFF <<  0x8)) >>  0x8,       \
        ((val) & (0xFF << 0x10)) >> 0x10,       \
        ((val) & (0xFF << 0x18)) >> 0x18

#define DW_OP_CONST8U(val)                      \
        0x0e, /* DW_OP_const8u */               \
        /* Individually place bytes */          \
        (val) & 0xFF,                           \
        ((val) & (0xFF <<  0x8)) >>  0x8,       \
        ((val) & (0xFF << 0x10)) >> 0x10,       \
        ((val) & (0xFF << 0x18)) >> 0x18,       \
        ((val) & (0xFF << 0x20)) >> 0x20,       \
        ((val) & (0xFF << 0x28)) >> 0x28,       \
        ((val) & (0xFF << 0x30)) >> 0x30,       \
        ((val) & (0xFF << 0x38)) >> 0x38

#define REG_AT_ADDR32(reg, addr)                                \
        .cfi_escape 0x10, /* DW_CFA_expression */               \
                    reg,                                        \
                    0x05, /* 5 byte expression follows */       \
                    DW_OP_CONST4U(addr)
#define REG_AT_ADDR64(reg, addr)                                \
        .cfi_escape 0x10, /* DW_CFA_expression */               \
                    reg,                                        \
                    0x09, /* 9 byte expression follows */       \
                    DW_OP_CONST8U(addr)

// 10 bytes LEB128 is enough to encode 64bit integer and we shouldn't
// really need anything longer than that.
#define COUNT_LEB128(lebs...)                                   \
        _COUNT_LEB128(lebs, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1)
#define _COUNT_LEB128(_1, _2, _3, _4, _5, _6, _7, _8, _9, _10, N, ...) N

#define REG_AT_REG_OFFSET(reg, base, lebs...)                                   \
        .cfi_escape 0x10, /* DW_CFA_expression */                               \
                    reg,                                                        \
                    (COUNT_LEB128(lebs) + 1), /* 1 byte + LEB128 bytes */       \
                    (0x70 + base), /* DW_OP_breg0 + base */                     \
                    lebs

#if defined(__i386__)
.text
.set syscallbuf_stub_alt_stack, preload_thread_locals
.set stub_scratch_1, preload_thread_locals + 8
.set alt_stack_nesting_level, preload_thread_locals + 12
.set saved_flags, preload_thread_locals + 16

.p2align 4

_syscallbuf_code_start:
/* Insert a NOP here so we have no symbol clashes. Otherwise
   in some configurations (gdb 7.7.1, Ubuntu 14.04) gdb sometimes gets confused.
 */
        nop


_syscallbuf_final_exit_instruction:
        jmp *(stub_scratch_1)

_syscall_hook_trampoline:
        .cfi_startproc
        /* Build a |struct syscall_info| by pushing all the syscall
         * args and the number onto the stack. */
                          /* struct syscall_info info; */
        pushl %ebp        /* info.args[5] = $ebp; */
        .cfi_adjust_cfa_offset 4
        .cfi_rel_offset %ebp, 0
        pushl %edi        /* info.args[4] = $edi; */
        .cfi_adjust_cfa_offset 4
        .cfi_rel_offset %edi, 0
        pushl %esi        /* info.args[3] = $esi; */
        .cfi_adjust_cfa_offset 4
        .cfi_rel_offset %esi, 0
        pushl %edx        /* info.args[2] = $edx; */
        .cfi_adjust_cfa_offset 4
        .cfi_rel_offset %edx, 0
        pushl %ecx        /* info.args[1] = $ecx; */
        .cfi_adjust_cfa_offset 4
        .cfi_rel_offset %ecx, 0
        pushl %ebx        /* info.args[0] = $ebx; */
        .cfi_adjust_cfa_offset 4
        .cfi_rel_offset %ebx, 0
        pushl %eax        /* info.no = $eax; */
        .cfi_adjust_cfa_offset 4

        /* $esp points at &info.  Push that pointer on the stack as
         * our arg for vsyscall_hook().
         * Use %ebp as our temporary CFA register here. Don't use %ebx or
         * any other GP register, since x86-64 gdb 7.7 (at least) treats all GP
         * regs other than %esp/%ebp as *signed* and sign-extends their values.
         * Having some CFA values sign-extended and others not breaks gdb
         * stack walking.
         */
        movl %esp, %ebp
        .cfi_def_cfa_register %ebp

        /* Align stack to 16 bytes */
        and $0xfffffff0,%esp

        /* Save XMM registers */
        sub $0x80,%esp
        movdqa %xmm0,(%esp)
        movdqa %xmm1,0x10(%esp)
        movdqa %xmm2,0x20(%esp)
        movdqa %xmm3,0x30(%esp)
        movdqa %xmm4,0x40(%esp)
        movdqa %xmm5,0x50(%esp)
        movdqa %xmm6,0x60(%esp)
        movdqa %xmm7,0x70(%esp)

        sub $12,%esp
        pushl %ebp

        call syscall_hook
        /* $eax = vsyscall_hook(&info); */

        movdqa 0x10(%esp),%xmm0
        movdqa 0x20(%esp),%xmm1
        movdqa 0x30(%esp),%xmm2
        movdqa 0x40(%esp),%xmm3
        movdqa 0x50(%esp),%xmm4
        movdqa 0x60(%esp),%xmm5
        movdqa 0x70(%esp),%xmm6
        movdqa 0x80(%esp),%xmm7

        mov $saved_flags, %esp
        popfw
        /* From here on, non-application flag changes are not allowed */

        /* Restore ESP */
        mov %ebp, %esp
        .cfi_def_cfa_register %esp

        /* $eax is now the syscall return value.  Erase |info.no| from the
         * stack so that we can restore the other registers we saved. */
        lea 4(%esp),%esp
        .cfi_adjust_cfa_offset -4

        /* Contract of __kernel_vsyscall() and real syscalls is that even
         * callee-save registers aren't touched, so we restore everything
         * here. */
        popl %ebx
        .cfi_adjust_cfa_offset -4
        .cfi_restore %ebx
        popl %ecx
        .cfi_adjust_cfa_offset -4
        .cfi_restore %ecx
        popl %edx
        .cfi_adjust_cfa_offset -4
        .cfi_restore %edx
        popl %esi
        .cfi_adjust_cfa_offset -4
        .cfi_restore %esi
        popl %edi
        .cfi_adjust_cfa_offset -4
        .cfi_restore %edi
        mov (alt_stack_nesting_level),%ebp
        lea -1(%ebp),%ebp
        mov %ebp,(alt_stack_nesting_level)
        popl %ebp
        .cfi_adjust_cfa_offset -4
        .cfi_restore %ebp

        ret
        .cfi_endproc
        .size _syscall_hook_trampoline, .-_syscall_hook_trampoline

#define SYSCALLHOOK_START(name) \
       .global name;            \
       .hidden name;            \
       .type name, @function;   \
name:                           \
       .cfi_startproc;          \
       .cfi_def_cfa_offset 0;   \
       .cfi_offset %eip, 0;     \
       .cfi_offset %esp, 4

#define SYSCALLHOOK_END(name)                                   \
        pop (stub_scratch_1);                                   \
        .cfi_adjust_cfa_offset -4;                              \
        pop %esp;                                               \
        .cfi_same_value %esp;                                   \
        REG_AT_ADDR32(0x08 /* %eip */, stub_scratch_1);         \
        jmp _syscallbuf_final_exit_instruction;                 \
       .cfi_endproc;                                            \
       .size name, .-name

SYSCALLHOOK_START(_syscall_hook_trampoline_3d_01_f0_ff_ff)
        call _syscall_hook_trampoline
        cmpl $0xfffff001,%eax
SYSCALLHOOK_END(_syscall_hook_trampoline_3d_01_f0_ff_ff)

SYSCALLHOOK_START(_syscall_hook_trampoline_90_90_90)
        call _syscall_hook_trampoline
SYSCALLHOOK_END(_syscall_hook_trampoline_90_90_90)

/* Declare gcc get_pc thunks here so they're in a known region of code */

        .global _get_pc_thunks_start
        .hidden _get_pc_thunks_start
_get_pc_thunks_start:

#define THUNK(name, reg) \
        .section        .text.__x86.get_pc_thunk.name,"axG",@progbits,__x86.get_pc_thunk.name,comdat; \
        .global  __x86.get_pc_thunk.name; \
        .hidden __x86.get_pc_thunk.name; \
        .type   __x86.get_pc_thunk.name, @function; \
__x86.get_pc_thunk.name: \
        .cfi_startproc; \
        movl    (%esp), %reg; \
        ret; \
        .cfi_endproc

THUNK(ax, eax)
THUNK(bx, ebx)
THUNK(cx, ecx)
THUNK(dx, edx)
THUNK(si, esi)
THUNK(di, edi)
THUNK(bp, ebp)

        .global _get_pc_thunks_end
        .hidden _get_pc_thunks_end
_get_pc_thunks_end:

#elif defined(__x86_64__)
        .text

        .set stub_scratch_1, preload_thread_locals + 16
        .set alt_stack_nesting_level, preload_thread_locals + 24
        .set saved_flags, preload_thread_locals + 28

        .p2align 4
_syscallbuf_code_start:

_syscall_hook_trampoline:
        .cfi_startproc
        /* Save RBX because we need a callee-saves register */
        pushq %rbx
        .cfi_adjust_cfa_offset 8
        .cfi_rel_offset %rbx, 0

        /* Build a |struct syscall_info| on the stack by pushing the arguments
           and syscall number. */
        pushq %r9
        .cfi_adjust_cfa_offset 8
        .cfi_rel_offset %r9, 0
        pushq %r8
        .cfi_adjust_cfa_offset 8
        .cfi_rel_offset %r8, 0
        pushq %r10
        .cfi_adjust_cfa_offset 8
        .cfi_rel_offset %r10, 0
        pushq %rdx
        .cfi_adjust_cfa_offset 8
        .cfi_rel_offset %rdx, 0
        pushq %rsi
        .cfi_adjust_cfa_offset 8
        .cfi_rel_offset %rsi, 0
        pushq %rdi
        .cfi_adjust_cfa_offset 8
        .cfi_rel_offset %rdi, 0
        pushq %rax
        .cfi_adjust_cfa_offset 8
        .cfi_rel_offset %rax, 0

        /* Align stack */
        mov %rsp,%rbx
        .cfi_def_cfa_register %rbx
        and $0xfffffffffffffff0,%rsp

        /* Save XMM registers */
        sub $0x80,%rsp
        movdqa %xmm0,(%rsp)
        movdqa %xmm1,0x10(%rsp)
        movdqa %xmm2,0x20(%rsp)
        movdqa %xmm3,0x30(%rsp)
        movdqa %xmm4,0x40(%rsp)
        movdqa %xmm5,0x50(%rsp)
        movdqa %xmm6,0x60(%rsp)
        movdqa %xmm7,0x70(%rsp)

        /* Save registers that aren't callee-saves preserved by syscall_hook,
           and that we aren't already restoring from the syscall args */
        push %rcx
        push %r11
        /* stack is 16-byte aligned again for entry to C */

        /* Call our hook. */
        mov %rbx,%rdi
        callq syscall_hook

        pop %r11
        pop %rcx

        /* Restore XMM registers */
        movdqa (%rsp),%xmm0
        movdqa 0x10(%rsp),%xmm1
        movdqa 0x20(%rsp),%xmm2
        movdqa 0x30(%rsp),%xmm3
        movdqa 0x40(%rsp),%xmm4
        movdqa 0x50(%rsp),%xmm5
        movdqa 0x60(%rsp),%xmm6
        movdqa 0x70(%rsp),%xmm7

        mov $saved_flags, %rsp
        popfw
        /* From here on, non-application flag changes are not allowed */

        mov %rbx,%rsp
        .cfi_def_cfa_register %rsp

        /* On entrance, we pushed the %rax, the syscall number. But we don't
           want to |pop %rax|, as that will overwrite our return value. Skip over it. */
        pop %rdi
        .cfi_adjust_cfa_offset -8

        /* We don't really *need* to restore these, since the kernel could have
           trashed them all anyway. But it seems reasonable to do so. */
        pop %rdi
        .cfi_adjust_cfa_offset -8
        .cfi_restore %rdi
        pop %rsi
        .cfi_adjust_cfa_offset -8
        .cfi_restore %rsi
        pop %rdx
        .cfi_adjust_cfa_offset -8
        .cfi_restore %rdx
        pop %r10
        .cfi_adjust_cfa_offset -8
        .cfi_restore %r10
        pop %r8
        .cfi_adjust_cfa_offset -8
        .cfi_restore %r8
        mov (alt_stack_nesting_level),%r9d
        lea -1(%r9),%r9
        mov %r9d,(alt_stack_nesting_level)
        pop %r9
        .cfi_adjust_cfa_offset -8
        .cfi_restore %r9

        pop %rbx
        .cfi_adjust_cfa_offset -8
        .cfi_restore %rbx

        /* ...and we're done. */
        ret
        .cfi_endproc
        .size _syscall_hook_trampoline, . - _syscall_hook_trampoline

_syscallbuf_final_exit_instruction:
        jmp *(stub_scratch_1)

/**
 * Ok, bear with me here. When gdb sees our stack switch, it gets suspicious and if
 * we're unlucky may decide that our unwind info is broken and abort the unwind. However,
 * it decides to allow the unwind to proceed anyway if we happen to be in a function called
 * __morestack (because that's what gcc calls its stack switching mechanism). Now,
 * GDB does the stack switching comparison based on the CFA. What we thus need to do is keep the
 * CFA pointing to the old stack until we get to a function named __morestack. We set the CFA for every
 * syscallhook to what it will be at the end of the function (which, well, is an ok definition
 * of the CFA). Then, we insert a __morestack function (still with the old CFA) that just jumps
 * through to the trampoline. This way, we can force gdb's stack switch detection to think the
 * stack switch happens between the hook and the common trampoline code (and add a __morestack
 * local symbol to the trampoline code to avoid GDB messing with our stack trace).
 */
#define CFA_AT_RSP_OFFSET(offset) \
.cfi_escape 0x0f, /* DW_CFA_def_cfa_expression */\
        0x03, /* 3 bytes follow */\
        0x77, offset, /* DW_OP_breg7, offset */\
        0x06; /* DW_OP_deref */

#define RSP_IS_CFA \
.cfi_escape 0x16, /* DW_CFA_val_expression */\
            0x7,  /* %rsp */\
            0;     /* 0 bytes follow */

#define RSP_IS_CFA_PLUS_OFFSET(offset) \
.cfi_escape 0x16, /* DW_CFA_val_expression */\
            0x7,  /* %rsp */\
            2,     /* 2 bytes follow */\
            0x23, /* DW_OP_plus_uconst */\
            offset;

#define RSP_IS_RSP_PLUS_OFFSET(offset) \
.cfi_escape 0x16, /* DW_CFA_val_expression */\
            0x07, /* %rsp */\
            0x02, /* 2 bytes follow */\
            0x77, offset; /* DW_OP_breg7, offset */

#define RIP_IS_DEREF_RSP(offset) REG_AT_REG_OFFSET(0x10 /* %rip */, 7, offset)

/**
 * On syscallhook entry, the stack has been switched to the end of per-task
 * scratch space, then the old RSP and the return address have been pushed.
 */
#define SYSCALLHOOK_START(name)    \
        .global name;              \
        .hidden name;              \
        .type name, @function;     \
name:                              \
        .cfi_startproc;            \
        CFA_AT_RSP_OFFSET(8)       \
        RSP_IS_CFA                 \
        RIP_IS_DEREF_RSP(0)

#define SYSCALLHOOK_END(name)                                   \
        pop (stub_scratch_1);                                   \
        CFA_AT_RSP_OFFSET(0)                                    \
        REG_AT_ADDR32(0x10 /* %rip */, stub_scratch_1);         \
        pop %rsp;                                               \
        .cfi_def_cfa %rsp, 0;                                   \
        jmp _syscallbuf_final_exit_instruction;                 \
        .cfi_endproc;                                           \
        .size name, .-name

/* See note above on what __morestack is for */
.global __morestack
.hidden __morestack
.type __morestack, @function
__morestack:
.cfi_startproc
CFA_AT_RSP_OFFSET(16)
RSP_IS_RSP_PLUS_OFFSET(8)
RIP_IS_DEREF_RSP(0)
callq _syscall_hook_trampoline
/* GDB likes to override valid CFI with its own heuristics if the current
   instruction is a retq. This becomes a problem here, because GDB will set
   a breakpoint at the next instruction after the callq when continuing out of
   `_syscall_hook_trampoline`. This `nop` makes said instruction not a retq,
   thus preventing that GDB heuristic from kicking in and letting GDB realize
   that it did in fact manage to step out of the `_syscall_hook_trampoline`
   frame. */
nop
retq
.cfi_endproc
.size __morestack, .-__morestack

SYSCALLHOOK_START(_syscall_hook_trampoline_48_3d_01_f0_ff_ff)
        callq __morestack
        cmpq $0xfffffffffffff001,%rax
SYSCALLHOOK_END(_syscall_hook_trampoline_48_3d_01_f0_ff_ff)

SYSCALLHOOK_START(_syscall_hook_trampoline_48_3d_00_f0_ff_ff)
        callq __morestack
        cmpq $0xfffffffffffff000,%rax
SYSCALLHOOK_END(_syscall_hook_trampoline_48_3d_00_f0_ff_ff)

SYSCALLHOOK_START(_syscall_hook_trampoline_48_85_c0)
        callq __morestack
        test %rax,%rax
SYSCALLHOOK_END(_syscall_hook_trampoline_48_85_c0)

SYSCALLHOOK_START(_syscall_hook_trampoline_3d_00_f0_ff_ff)
        callq __morestack
        cmpl $0xfffff000,%eax
SYSCALLHOOK_END(_syscall_hook_trampoline_3d_00_f0_ff_ff)

SYSCALLHOOK_START(_syscall_hook_trampoline_48_89_45_f8)
        callq __morestack
        mov %rax,-8(%rbp)
SYSCALLHOOK_END(_syscall_hook_trampoline_48_89_45_f8)

SYSCALLHOOK_START(_syscall_hook_trampoline_48_89_c3)
        callq __morestack
        mov %rax,%rbx
SYSCALLHOOK_END(_syscall_hook_trampoline_48_89_c3)

SYSCALLHOOK_START(_syscall_hook_trampoline_48_8b_3c_24)
         callq __morestack
         /* The original instruction after the syscall is movq (%rsp),%rdi. */
         movq 8(%rsp),%rdi
         movq (%rdi),%rdi
SYSCALLHOOK_END(_syscall_hook_trampoline_48_8b_3c_24)

SYSCALLHOOK_START(_syscall_hook_trampoline_4c_8b_0d)
        callq __morestack
        push %rax
        push %rbx
        /* Get return address into %rbx */
        mov 16(%rsp),%rbx
        /* Get PC-relative offset of patched instruction into %eax */
        mov -4(%rbx),%eax
        movsx %eax,%rax
        mov (%rbx,%rax),%r9
        pop %rbx
        pop %rax
SYSCALLHOOK_END(_syscall_hook_trampoline_4c_8b_0d)

SYSCALLHOOK_START(_syscall_hook_trampoline_5a_5e_c3)
        .cfi_offset %rip, 16
        RSP_IS_CFA_PLUS_OFFSET(24)
        callq __morestack
        /* The original instructions after the syscall are
           pop %rdx; pop %rsi; retq. */
        /* We're not returning to the dynamically generated stub, so
           we need to fix the stack pointer ourselves. */
        pop %rdx
        CFA_AT_RSP_OFFSET(0)
        pop %rsp
        .cfi_def_cfa %rsp, 0;
        pop %rdx
        .cfi_adjust_cfa_offset -8
        pop %rsi
        .cfi_adjust_cfa_offset -8
        pop (stub_scratch_1)
        .cfi_adjust_cfa_offset -8
        jmp _syscallbuf_final_exit_instruction

        .cfi_endproc
        .size _syscall_hook_trampoline_5a_5e_c3, .-_syscall_hook_trampoline_5a_5e_c3

SYSCALLHOOK_START(_syscall_hook_trampoline_89_c2_f7_da)
        call __morestack
        mov %eax,%edx
        neg %edx
SYSCALLHOOK_END(_syscall_hook_trampoline_89_c2_f7_da)

SYSCALLHOOK_START(_syscall_hook_trampoline_90_90_90)
        call __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_90_90_90)

SYSCALLHOOK_START(_syscall_hook_trampoline_ba_01_00_00_00)
        call __morestack
        mov $1,%edx
SYSCALLHOOK_END(_syscall_hook_trampoline_ba_01_00_00_00)

SYSCALLHOOK_START(_syscall_hook_trampoline_89_c1_31_d2)
        call __morestack
        mov %eax,%ecx
        xor %edx,%edx
SYSCALLHOOK_END(_syscall_hook_trampoline_89_c1_31_d2)

SYSCALLHOOK_START(_syscall_hook_trampoline_c3_nop)
        .cfi_offset %rip, 16
        RSP_IS_CFA_PLUS_OFFSET(24)
        callq __morestack
        /* The original instructions after the syscall are
           retq; nopl 0x0(%rax,%rax,1) */
        /* We're not returning to the dynamically generated stub, so
           we need to fix the stack pointer ourselves. */
        pop %rdx
        CFA_AT_RSP_OFFSET(0)
        pop %rsp
        .cfi_def_cfa %rsp, 0;
        pop (stub_scratch_1)
        .cfi_adjust_cfa_offset -8
        jmp _syscallbuf_final_exit_instruction

        .cfi_endproc
        .size _syscall_hook_trampoline_c3_nop, .-_syscall_hook_trampoline_c3_nop

SYSCALLHOOK_START(_syscall_hook_trampoline_40_80_f6_81)
	xor $0x81, %sil
	call __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_40_80_f6_81)

SYSCALLHOOK_START(_syscall_hook_trampoline_48_8d_b3_f0_08_00_00)
	lea    0x8f0(%rbx),%rsi
        callq __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_48_8d_b3_f0_08_00_00)

SYSCALLHOOK_START(_syscall_hook_trampoline_49_89_ca)
	mov %rcx, %r10
	call __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_49_89_ca)

SYSCALLHOOK_START(_syscall_hook_trampoline_48_89_c1)
        callq __morestack
        mov %rax, %rcx
SYSCALLHOOK_END(_syscall_hook_trampoline_48_89_c1)

#define MOV_RDX_VARIANTS \
  MOV_RDX_TO_REG(48, d0) \
  MOV_RDX_TO_REG(48, d1) \
  MOV_RDX_TO_REG(48, d2) \
  MOV_RDX_TO_REG(48, d3) \
  MOV_RDX_TO_REG(48, d4) \
  MOV_RDX_TO_REG(48, d5) \
  MOV_RDX_TO_REG(48, d6) \
  MOV_RDX_TO_REG(48, d7) \
  MOV_RDX_TO_REG(49, d0) \
  MOV_RDX_TO_REG(49, d1) \
  MOV_RDX_TO_REG(49, d2) \
  MOV_RDX_TO_REG(49, d3) \
  MOV_RDX_TO_REG(49, d4) \
  MOV_RDX_TO_REG(49, d5) \
  MOV_RDX_TO_REG(49, d6) \
  MOV_RDX_TO_REG(49, d7)

#define MOV_RDX_TO_REG(rex, op) \
SYSCALLHOOK_START(_syscall_hook_trampoline_##rex##_89_##op); \
        callq __morestack;                                   \
        .byte 0x##rex, 0x89, 0x##op;                         \
SYSCALLHOOK_END(_syscall_hook_trampoline_##rex##_89_##op);

  MOV_RDX_VARIANTS

SYSCALLHOOK_START(_syscall_hook_trampoline_48_c1_e2_20)
        callq __morestack
        shl $32, %rdx
SYSCALLHOOK_END(_syscall_hook_trampoline_48_c1_e2_20)

SYSCALLHOOK_START(_syscall_hook_trampoline_49_8b_44_24_28)
        callq __morestack
        mov 0x28(%r12),%rax
SYSCALLHOOK_END(_syscall_hook_trampoline_49_8b_44_24_28)

SYSCALLHOOK_START(_syscall_hook_trampoline_4c_89_f7)
        mov %r14, %rdi
        callq __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_4c_89_f7)

SYSCALLHOOK_START(_syscall_hook_trampoline_4c_89_ff)
        mov %r15, %rdi
        callq __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_4c_89_ff)

SYSCALLHOOK_START(_syscall_hook_trampoline_49_c7_c1_ff_ff_ff_ff)
        mov $0xffffffffffffffff,%r9
        callq __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_49_c7_c1_ff_ff_ff_ff)

SYSCALLHOOK_START(_syscall_hook_trampoline_b8_0e_00_00_00)
        mov $0x0e,%eax
        callq __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_b8_0e_00_00_00)

SYSCALLHOOK_START(_syscall_hook_trampoline_b8_11_01_00_00)
        mov $0x111,%eax
        callq __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_b8_11_01_00_00)

SYSCALLHOOK_START(_syscall_hook_trampoline_b8_ca_00_00_00)
        mov $0xca,%eax
        callq __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_b8_ca_00_00_00)

SYSCALLHOOK_START(_syscall_hook_trampoline_be_18_00_00_00)
        mov $0x18,%esi
        callq __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_be_18_00_00_00)

SYSCALLHOOK_START(_syscall_hook_trampoline_48_89_e5)
        /* Previous RSP is stored on the stack above our return address */
        mov 8(%rsp),%rbp
        callq __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_48_89_e5)

SYSCALLHOOK_START(_syscall_hook_trampoline_48_8b_45_10)
        mov    0x10(%rbp),%rax
        callq __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_48_8b_45_10)

SYSCALLHOOK_START(_syscall_hook_trampoline_48_89_fb)
        mov %rdi,%rbx
        callq __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_48_89_fb)

SYSCALLHOOK_START(_syscall_hook_trampoline_nops)
        callq __morestack
SYSCALLHOOK_END(_syscall_hook_trampoline_nops)

#elif defined(__aarch64__)
        .text

        .set syscallbuf_stub_alt_stack, preload_thread_locals
        .set stub_scratch_1, preload_thread_locals + 16
        .set alt_stack_nesting_level, preload_thread_locals + 24
        .set stub_scratch_2, preload_thread_locals + 8 * 13

// Store a pair of x registers to stack at offset sp.
// Assuming that CFA register is sp
#define STPX_STACK(r1, r2, offset)              \
        stp     x##r1, x##r2, [sp, offset];     \
        .cfi_rel_offset x##r1, offset;          \
        .cfi_rel_offset x##r2, offset + 8

#define LDPX_STACK(r1, r2, offset)              \
        ldp     x##r1, x##r2, [sp, offset];     \
        .cfi_same_value x##r1;                  \
        .cfi_same_value x##r2

// Store a pair of q registers to stack at offset sp.
// Assuming that CFA register is sp
#define STPQ_STACK(r1, r2, offset)              \
        stp     q##r1, q##r2, [sp, offset];     \
        .cfi_rel_offset q##r1, offset;          \
        .cfi_rel_offset q##r2, offset + 16

#define LDPQ_STACK(r1, r2, offset)              \
        ldp     q##r1, q##r2, [sp, offset];     \
        .cfi_same_value q##r1;                  \
        .cfi_same_value q##r2

// Mark all temporary registers as same_value except x8 and x15
#define SAME_VALUE_X_NO8_NO15   \
        .cfi_same_value x0;     \
        .cfi_same_value x1;     \
        .cfi_same_value x2;     \
        .cfi_same_value x3;     \
        .cfi_same_value x4;     \
        .cfi_same_value x5;     \
        .cfi_same_value x6;     \
        .cfi_same_value x7;     \
        .cfi_same_value x9;     \
        .cfi_same_value x10;    \
        .cfi_same_value x11;    \
        .cfi_same_value x12;    \
        .cfi_same_value x13;    \
        .cfi_same_value x14;    \
        .cfi_same_value x16;    \
        .cfi_same_value x17;    \
        .cfi_same_value x18

#define SAME_VALUE_X            \
        SAME_VALUE_X_NO8_NO15;  \
        .cfi_same_value x8;     \
        .cfi_same_value x15

#define SAME_VALUE_ALL_Q        \
        .cfi_same_value q0;     \
        .cfi_same_value q1;     \
        .cfi_same_value q2;     \
        .cfi_same_value q3;     \
        .cfi_same_value q4;     \
        .cfi_same_value q5;     \
        .cfi_same_value q6;     \
        .cfi_same_value q7;     \
        .cfi_same_value q8;     \
        .cfi_same_value q9;     \
        .cfi_same_value q10;    \
        .cfi_same_value q11;    \
        .cfi_same_value q12;    \
        .cfi_same_value q13;    \
        .cfi_same_value q14;    \
        .cfi_same_value q15;    \
        .cfi_same_value q16;    \
        .cfi_same_value q17;    \
        .cfi_same_value q18;    \
        .cfi_same_value q19;    \
        .cfi_same_value q20;    \
        .cfi_same_value q21;    \
        .cfi_same_value q22;    \
        .cfi_same_value q23;    \
        .cfi_same_value q24;    \
        .cfi_same_value q25;    \
        .cfi_same_value q26;    \
        .cfi_same_value q27;    \
        .cfi_same_value q28;    \
        .cfi_same_value q29;    \
        .cfi_same_value q30;    \
        .cfi_same_value q31

        .p2align 4
_syscallbuf_code_start:

_syscall_hook_trampoline:
        // stack frame:
        // 208-688: q2 - q31
        // 128-200: x10 - x18
        // 112-128: x7, x9
        // 104-112: x6
        // 48-104: syscall_info
        // 32-48: x29, x30
        // 0-32: q0, q1
        .cfi_startproc
        // GAS correctly put these in CIE as long as they
        // appears right after .cfi_startproc
        SAME_VALUE_X
        SAME_VALUE_ALL_Q
        // Store the vector registers at the bottom so that we can take advantage of
        // the larger pre-offset that can be encoded in the instruction
        // to adjust the stack pointer.
        stp     q0, q1, [sp, -688]!
        .cfi_def_cfa_offset 688
        .cfi_rel_offset q0, 0
        .cfi_rel_offset q1, 0 + 16
        STPX_STACK(29, 30, 32)
        /* Build a |struct syscall_info| on the stack by pushing the arguments
           and syscall number. */
        STPX_STACK(8, 0, 48)
        add     x0, sp, 48 // x0 saved, store new argument for syscall_hook in x0.
        STPX_STACK(1, 2, 64)
        STPX_STACK(3, 4, 80)
        STPX_STACK(5, 6, 96)
        STPX_STACK(7, 9, 112)
        STPX_STACK(10, 11, 128)
        STPX_STACK(12, 13, 144)
        STPX_STACK(14, 15, 160)
        STPX_STACK(16, 17, 176)
        str     x18, [sp, 192]
        .cfi_rel_offset x18, 192
        STPQ_STACK(2, 3, 208)
        STPQ_STACK(4, 5, 240)
        STPQ_STACK(6, 7, 272)
        // function call only maintain the bottom half of v8-v15
        // whereas syscall maintains all the v registers
        // so we actually need to save and restore v8-v15 as well...
        // (in principle we could save only the upper half but
        //  that's too much effort especially for the unwind info...)
        STPQ_STACK(8, 9, 304)
        STPQ_STACK(10, 11, 336)
        STPQ_STACK(12, 13, 368)
        STPQ_STACK(14, 15, 400)
        STPQ_STACK(16, 17, 432)
        STPQ_STACK(18, 19, 464)
        STPQ_STACK(20, 21, 496)
        STPQ_STACK(22, 23, 528)
        STPQ_STACK(24, 25, 560)
        STPQ_STACK(26, 27, 592)
        STPQ_STACK(28, 29, 624)
        STPQ_STACK(30, 31, 656)

        bl      syscall_hook

        movz    x29, #:abs_g1:alt_stack_nesting_level // assume 32bit address
        movk    x29, #:abs_g0_nc:alt_stack_nesting_level
        ldr     w30, [x29]
        sub     w30, w30, 1
        str     w30, [x29]

        ldp     x29, x30, [sp, 32]
        .cfi_same_value x29
        // x30 should not use same_value since it's value is changed
        // by the function call instruction
        .cfi_restore x30
        ldr     x8, [sp, 48]
        .cfi_same_value x8
        LDPX_STACK(1, 2, 64)
        LDPX_STACK(3, 4, 80)
        LDPX_STACK(5, 6, 96)
        LDPX_STACK(7, 9, 112)
        LDPX_STACK(10, 11, 128)
        LDPX_STACK(14, 15, 160)
        LDPX_STACK(16, 17, 176)
        ldr     x18, [sp, 192]
        .cfi_same_value x18

        LDPQ_STACK(2, 3, 208)
        LDPQ_STACK(4, 5, 240)
        LDPQ_STACK(6, 7, 272)
        LDPQ_STACK(8, 9, 304)
        LDPQ_STACK(10, 11, 336)
        LDPQ_STACK(12, 13, 368)
        LDPQ_STACK(14, 15, 400)
        LDPQ_STACK(16, 17, 432)
        LDPQ_STACK(18, 19, 464)
        LDPQ_STACK(20, 21, 496)
        LDPQ_STACK(22, 23, 528)
        LDPQ_STACK(24, 25, 560)
        LDPQ_STACK(26, 27, 592)
        LDPQ_STACK(28, 29, 624)
        LDPQ_STACK(30, 31, 656)

        ldp     q0, q1, [sp], 688
        .cfi_same_value q0
        .cfi_same_value q1
        .cfi_def_cfa_offset 0
        ret
        .cfi_endproc
        .size   _syscall_hook_trampoline, .-_syscall_hook_trampoline

/**
 * On syscallhook entry, we are still on the old stack,
 * with x30 (lr) points to right after the blr instruction that got us here.
 * The old values of x15 and x30 are saved to [x8], which is the syscall number
 * with an offset to land in the stub_scratch_2 area.
 */
        .globl _syscall_hook_trampoline_raw
        .hidden _syscall_hook_trampoline_raw
        .type _syscall_hook_trampoline_raw, @function
_syscall_hook_trampoline_raw:
        .cfi_startproc
        // GAS correctly put these in CIE as long as they
        // appears right after .cfi_startproc
        .cfi_return_column 32 // pc
        SAME_VALUE_X_NO8_NO15
        SAME_VALUE_ALL_Q
        // We define CFA as the value of the stack pointer when we enter this function
        // as specified in aadwarf64.
        // Since we aren't using the caller stack, none of the registers
        // we save will be in the CFA...
        .cfi_def_cfa sp, 0
        REG_AT_REG_OFFSET(0x20 /* pc */, 30, 16)
        REG_AT_REG_OFFSET(0x0f /* x15 */, 8,
                          (stub_scratch_2 - preload_thread_locals) | 0x80, 0)
        REG_AT_REG_OFFSET(0x1e /* x30 */, 8,
                          (stub_scratch_2 - preload_thread_locals + 8) | 0x80, 0)
        // x8 = x8 - preload_thread_locals
        // The last byte of the signed number LEB128 contains the top 4 bits
        // from the 32bit negative number (obtained using the shifted 0xF mask)
        // and 3 bits of leading ones above it (the `or`ing of the `0x70`).
        // The top bit of the byte is 0 signaling the end of the LEB128 encoding.
        .cfi_escape     0x16, /* DW_CFA_val_expression */                       \
                        0x08, /* x8 */                                          \
                        0x06, /* length 6 */                                    \
                        0x78, /* DW_OP_breg8 */                                 \
                        ((-preload_thread_locals) & 0x7F) | 0x80,               \
                        ((-preload_thread_locals) & (0x7F << 7)) >> 7 | 0x80,   \
                        ((-preload_thread_locals) & (0x7F << 14)) >> 14 | 0x80, \
                        ((-preload_thread_locals) & (0x7F << 21)) >> 21 | 0x80, \
                        ((-preload_thread_locals) & ( 0xF << 28)) >> 28 | 0x70
        // old gcc version doesn't want to encode bti
        // unless we specify armv8.5-a even though this was in the nop space.
        .inst   0xd503245f // bti     c
        mov     x15, preload_thread_locals
        // Stash away x30 so that we can have two registers to use again
        // we can't use stub_scratch_2 since we might overwrite the data there
        str     x30, [x15, stub_scratch_1 - preload_thread_locals]
        .cfi_escape     0x10, /* DW_CFA_expression */   \
                        0x20, /* pc */                  \
                        0x08, /* length 8 */            \
                        DW_OP_CONST4U(stub_scratch_1),  \
                        0x06, /* DW_OP_deref */         \
                        0x23, /* DW_OP_plus_uconst */   \
                        16
        // Move the register stash region from
        // `x8 + stub_scratch_2 - preload_thread_locals`
        // (i.e. `stub_scratch_2 + original_x8`) to the start of `stub_scratch_2`
        // Do it in the forward order since we know x8 >= stub_scratch_2
        ldr     x30, [x8, stub_scratch_2 - preload_thread_locals]
        str     x30, [x15, stub_scratch_2 - preload_thread_locals]
        ldr     x30, [x8, stub_scratch_2 - preload_thread_locals + 8]
        str     x30, [x15, stub_scratch_2 - preload_thread_locals + 8]
        // Restore x8
        movk    x8, 0, lsl 16
        .cfi_same_value x8
        REG_AT_ADDR32(0x0f /* x15 */, stub_scratch_2)
        REG_AT_ADDR32(0x1e /* x30 */, stub_scratch_2 + 8)

        cmp     x8, 0xdc // SYS_clone
        .cfi_remember_state
        b.eq    .Lfallback_rawsyscall

        ldr     w30, [x15, alt_stack_nesting_level - preload_thread_locals]
        cmp     w30, 0
        add     w30, w30, 1
        str     w30, [x15, alt_stack_nesting_level - preload_thread_locals]

        b.ne    .Lnest_syscall_hook_trampoline_raw
        ldr     x30, [x15, syscallbuf_stub_alt_stack - preload_thread_locals]
        sub     x30, x30, 48
        b       .Lstackset_syscall_hook_trampoline_raw
.Lnest_syscall_hook_trampoline_raw:
        sub     x30, sp, 48
.Lstackset_syscall_hook_trampoline_raw:
        // Now x30 points to the new stack with 48 bytes of space allocated

        // Move sp into a normal register. Otherwise we can't store it
        mov     x15, sp
        // Save sp to new stack.
        str     x15, [x30, 16]
        mov     sp, x30
        REG_AT_REG_OFFSET(0x1f /* sp */, 31, 16)
        .cfi_escape     0x0f, /* DW_CFA_def_cfa_expression */   \
                        0x03, /* 3 bytes follow */              \
                        0x8f, /* DW_OP_breg31 */                \
                        16,                                     \
                        0x06 /* DW_OP_deref */
        // sp is switched, x15 and x30 are free to use
        // [stub_scratch_1] holds the stub address

        // Now we need to construct the stack frame, with everything
        // in the scratch area copied over so that we can nest again.
        mov     x15, preload_thread_locals
        // load runtime stub address
        ldr     x30, [x15, stub_scratch_1 - preload_thread_locals]
        // save stub return address
        str     x30, [sp]
        // load syscall return address
        ldr     x30, [x30, 16]
        str     x30, [sp, 8]
        ldr     x30, [x15, stub_scratch_2 - preload_thread_locals]
        str     x30, [sp, 24]
        ldr     x30, [x15, stub_scratch_2 - preload_thread_locals + 8]
        str     x30, [sp, 32]

        // stackframe layout
        // 32: original x30
        // 24: original x15
        // 16: original sp
        // 8: return address to syscall
        // 0: return address to stub
        REG_AT_REG_OFFSET(0x20 /* pc */, 31, 8)
        REG_AT_REG_OFFSET(0x0f /* x15 */, 31, 24)
        REG_AT_REG_OFFSET(0x1e /* x30 */, 31, 32)

        bl _syscall_hook_trampoline

/**
 * The _syscall_hook_trampoline restores all the registers to the previous values
 * (minus the register for syscall return value) so we just need to restore
 * the registers we’ve overwritten by the end of the stack switch,
 * i.e. x15 , x30 and sp.
 * x15 and x30 will be restored when we get back to the stub
 * so we don’t need to restore them here but we do need to copy their values
 * to stub_scratch_2 again so that the stub can restore them
 * (since without a valid stack that is still the only memory
 * we can use to restore things).
 * We also need to store the return address to stub_scratch_1
 * since that’ll help rr with setting breakpoint.
 */

        movz    x15, #:abs_g1:stub_scratch_2 // assume 32bit address
        movk    x15, #:abs_g0_nc:stub_scratch_2
        ldr     x30, [sp, 24] // x15
        str     x30, [x15]
        ldr     x30, [sp, 32] // x30
        str     x30, [x15, 8]
        REG_AT_ADDR32(0x0f /* x15 */, stub_scratch_2)
        REG_AT_ADDR32(0x1e /* x30 */, stub_scratch_2 + 8)
        ldr     x30, [sp, 8] // syscall return address
        // tell rr breakpoint handling where we are going
        str     x30, [x15, stub_scratch_1 - stub_scratch_2]
        REG_AT_ADDR32(0x20 /* pc */, stub_scratch_1)
        ldr     x30, [sp] // stub return address
        ldr     x15, [sp, 16] // sp
        mov     sp, x15
        .cfi_restore sp
        .cfi_def_cfa sp, 0
        movz    x15, #:abs_g1:stub_scratch_2 // assume 32bit address
        movk    x15, #:abs_g0_nc:stub_scratch_2
_syscallbuf_final_exit_instruction:
        ret

.Lfallback_rawsyscall:
        .cfi_restore_state
        // Must not touch sp in this branch.
        // Use x15 to remember the return address since we are only copying
        // the first two elements of stub_scratch_2 for the child.
        ldr     x15, [x15, stub_scratch_1 - preload_thread_locals]
        REG_AT_REG_OFFSET(0x20 /* pc */, 15, 16)
        mov     x30, 0x70000000 // RR_PAGE_SYSCALL_TRACED
        blr     x30
        // stub_scratch_2 content is maintained by rr
        // we need to put the syscall return address in stub_scratch_1
        movz    x30, #:abs_g1:stub_scratch_2 // assume 32bit address
        movk    x30, #:abs_g0_nc:stub_scratch_2
        str     x15, [x30, 16] // stash away stub address
        ldr     x15, [x15, 16] // syscall return address
        .cfi_register 32, x15
        str     x15, [x30, stub_scratch_1 - stub_scratch_2]
        REG_AT_ADDR32(0x20 /* pc */, stub_scratch_1)
        mov     x15, x30
        ldr     x30, [x15, 16]
        b       _syscallbuf_final_exit_instruction

        .cfi_endproc
        .size _syscall_hook_trampoline_raw, .-_syscall_hook_trampoline_raw

#elif defined(__powerpc64__)
        .text

        .set syscallbuf_stub_alt_stack, preload_thread_locals
        .set stub_scratch_1, preload_thread_locals + 16
        .set alt_stack_nesting_level, preload_thread_locals + 24
        .set stub_scratch_2, preload_thread_locals + 8 * 13

        .p2align 4
_syscallbuf_code_start:

/**
 * PPC64LE syscall hook trampoline.
 *
 * On entry from _syscall_hook_trampoline_raw:
 *   r0 = syscall number
 *   r3-r8 = syscall args
 *   LR = return address (set by bl from _raw)
 *   All other volatile registers have their pre-syscall values.
 *
 * We save all volatile registers that the kernel would preserve across
 * a syscall but that a C function call would clobber, build a
 * struct syscall_info on the stack, call syscall_hook(), and restore.
 *
 * struct syscall_info { long no; long args[6]; } = 56 bytes.
 *
 * Stack frame = 352 bytes (16-byte aligned), layout from sp:
 *   0-31:    ABI-mandated header (backchain, CR, LR, TOC save areas)
 *   32-95:   ELFv2 parameter save area (8 slots × 8 bytes) — reserved
 *            for syscall_hook()'s callee use
 *   96-207:  volatile FPRs f13..f0 (14 × 8 = 112 bytes)
 *   208-239: volatile GPRs r12, r11, r10, r9
 *   240-295: struct syscall_info (no + args[0..5] = 56 bytes)
 *   296:     saved r2 (TOC)
 *   304:     saved CR
 *   312:     saved XER
 *   320:     saved CTR
 *   328-351: padding for 16-byte alignment
 *   352+16:  saved LR (in caller's LR save area per ELFv2 ABI)
 */
_syscall_hook_trampoline:
        .cfi_startproc
        /* Allocate 352-byte frame.
           Frame layout (sp+0 = bottom, sp+352 = caller's sp):
             sp+0:    backchain (set by stdu)
             sp+8:    (ABI reserved)
             sp+16:   LR save area (ABI — callee of syscall_hook writes here)
             sp+24:   (ABI reserved)
             sp+32:   \
             ...       > ELFv2 parameter save area (64 bytes, reserved for callee)
             sp+88:   /
             sp+96:   fpr13
             sp+104:  fpr12
             sp+112:  fpr11
             sp+120:  fpr10
             sp+128:  fpr9
             sp+136:  fpr8
             sp+144:  fpr7
             sp+152:  fpr6
             sp+160:  fpr5
             sp+168:  fpr4
             sp+176:  fpr3
             sp+184:  fpr2
             sp+192:  fpr1
             sp+200:  fpr0
             sp+208:  saved r12
             sp+216:  saved r11
             sp+224:  saved r10
             sp+232:  saved r9
             sp+240:  syscall_info.no    (r0)       <- struct start
             sp+248:  syscall_info.args[0] (r3)
             sp+256:  syscall_info.args[1] (r4)
             sp+264:  syscall_info.args[2] (r5)
             sp+272:  syscall_info.args[3] (r6)
             sp+280:  syscall_info.args[4] (r7)
             sp+288:  syscall_info.args[5] (r8)     <- struct end
             sp+296:  saved r2 (TOC)
             sp+304:  saved CR
             sp+312:  saved XER
             sp+320:  saved CTR
             sp+328-351: padding
             sp+352:  caller's backchain
             sp+368:  caller's LR save (352+16)
        */
        stdu    1, -352(1)
        .cfi_def_cfa_offset 352
        /* Save the syscall number (r0) FIRST, before mflr clobbers it */
        std     0, 240(1)               /* syscall_info.no */
        /* Now save LR (using r0, which is now free) */
        mflr    0
        std     0, 352+16(1)            /* LR into caller's LR save area */
        .cfi_offset lr, 16
        /* Save other special registers using r12 as scratch */
        mfctr   12
        std     12, 320(1)              /* CTR */
        mfxer   12
        std     12, 312(1)              /* XER */
        mfcr    12
        std     12, 304(1)              /* CR */
        std     2, 296(1)               /* TOC */
        .cfi_offset r2, -56

        /* Build struct syscall_info: no at +240, args[0]-[5] at +248..+288.
           Must be stored in ascending order to match C struct layout. */
        std     3, 248(1)               /* args[0] = r3 */
        std     4, 256(1)               /* args[1] = r4 */
        std     5, 264(1)               /* args[2] = r5 */
        std     6, 272(1)               /* args[3] = r6 */
        std     7, 280(1)               /* args[4] = r7 */
        std     8, 288(1)               /* args[5] = r8 */

        /* Save remaining volatile GPRs */
        std     9, 232(1)
        .cfi_offset r9, -120
        std     10, 224(1)
        .cfi_offset r10, -128
        std     11, 216(1)
        .cfi_offset r11, -136
        std     12, 208(1)
        .cfi_offset r12, -144

        /* Save volatile FPRs (f0-f13) */
        stfd    0, 200(1)
        stfd    1, 192(1)
        stfd    2, 184(1)
        stfd    3, 176(1)
        stfd    4, 168(1)
        stfd    5, 160(1)
        stfd    6, 152(1)
        stfd    7, 144(1)
        stfd    8, 136(1)
        stfd    9, 128(1)
        stfd    10, 120(1)
        stfd    11, 112(1)
        stfd    12, 104(1)
        stfd    13, 96(1)

        /* Set up argument for syscall_hook: pointer to syscall_info */
        addi    3, 1, 240

        /* Call syscall_hook(). Return value will be in r3. */
        bl      syscall_hook
        nop                             /* TOC restore nop */

        /* r3 now contains the syscall return value.
           Restore all saved volatile registers. */

        /* Decrement alt_stack_nesting_level */
        lis     12, (alt_stack_nesting_level >> 16)
        ori     12, 12, (alt_stack_nesting_level & 0xFFFF)
        lwz     11, 0(12)
        addi    11, 11, -1
        stw     11, 0(12)

        /* Restore volatile FPRs */
        lfd     0, 200(1)
        lfd     1, 192(1)
        lfd     2, 184(1)
        lfd     3, 176(1)
        lfd     4, 168(1)
        lfd     5, 160(1)
        lfd     6, 152(1)
        lfd     7, 144(1)
        lfd     8, 136(1)
        lfd     9, 128(1)
        lfd     10, 120(1)
        lfd     11, 112(1)
        lfd     12, 104(1)
        lfd     13, 96(1)

        /* Restore volatile GPRs (not r3 — it has the return value) */
        ld      4, 256(1)
        ld      5, 264(1)
        ld      6, 272(1)
        ld      7, 280(1)
        ld      8, 288(1)
        ld      9, 232(1)
        ld      10, 224(1)
        ld      11, 216(1)
        ld      12, 208(1)

        /* Restore TOC */
        ld      2, 296(1)

        /* Restore special registers */
        ld      0, 304(1)               /* CR */
        mtcr    0
        ld      0, 312(1)               /* XER */
        mtxer   0
        ld      0, 320(1)               /* CTR */
        mtctr   0

        /* Restore LR and frame */
        ld      0, 352+16(1)            /* LR */
        mtlr    0
        addi    1, 1, 352
        .cfi_def_cfa_offset 0

        blr
        .cfi_endproc
        .size   _syscall_hook_trampoline, .-_syscall_hook_trampoline

/**
 * _syscall_hook_trampoline_raw / _syscall_hook_trampoline_raw_scv
 *
 * Entry points from patched syscall sites. The monkeypatcher replaces
 * `sc` or `scv` instructions with a branch to a generated stub, which
 * then jumps here.
 *
 * There are TWO entry points because `sc` and `scv` use different error
 * return conventions:
 *   - `sc`:  error → r3 = positive errno, CR0.SO = 1
 *   - `scv`: error → r3 = negative errno (like Linux convention)
 *
 * syscall_hook() returns Linux convention (negative errno on error).
 * The `sc` trampoline must convert back to sc convention before returning
 * to glibc's sc wrapper. The `scv` trampoline returns as-is.
 *
 * On entry:
 *   - r0 = syscall number (was set up for sc/scv)
 *   - r3-r8 = syscall arguments
 *   - LR = return address (past the patched sc/scv site) set by bctrl in stub
 *   - The original LR of the caller is saved by the stub into stub_scratch_1
 *   - r12 = address of this function (set by stub for ELFv2 entry)
 *   - r1 = original stack pointer (not yet switched)
 *
 * Frame layout (96 bytes, 16-byte aligned):
 *     0(sp):   backchain pointer (ABI)
 *     8(sp):   CR save word (ABI)
 *     16(sp):  LR save area (ABI) — callee writes here
 *     24(sp):  TOC save (ABI)
 *     32(sp):  stub return address (r11 = LR from stub)
 *     40(sp):  original r1 (sp)
 *     48(sp):  saved r0 (syscall number)
 *     56(sp):  original LR (from stub_scratch_1)
 *     64(sp):  caller's r2 (libc's TOC, saved from r9)
 *     72(sp):  instruction type flag (0 = sc, 1 = scv)
 *     80-95:   padding for 16-byte alignment
 */

/**
 * _syscall_hook_trampoline_raw_scv — entry point for patched `scv` sites.
 * Sets instruction type flag to 1 (scv) and falls through to shared body.
 */
        .globl _syscall_hook_trampoline_raw_scv
        .hidden _syscall_hook_trampoline_raw_scv
        .type _syscall_hook_trampoline_raw_scv, @function
_syscall_hook_trampoline_raw_scv:
        .cfi_startproc
        .cfi_def_cfa r1, 0

        /* Save LR (return address from stub) into r11 temporarily. */
        mflr    11

        /* ELFv2 TOC setup using r12 */
        mr      9, 2
        addis   2, 12, (.TOC. - _syscall_hook_trampoline_raw_scv)@ha
        addi    2, 2, (.TOC. - _syscall_hook_trampoline_raw_scv)@l

        /* Set instruction type flag: 1 = scv */
        li      10, 1
        b       .Lraw_common_ppc64le

        .cfi_endproc
        .size _syscall_hook_trampoline_raw_scv, .-_syscall_hook_trampoline_raw_scv

/**
 * _syscall_hook_trampoline_raw — entry point for patched `sc` sites.
 * Sets instruction type flag to 0 (sc) and falls through to shared body.
 */
        .globl _syscall_hook_trampoline_raw
        .hidden _syscall_hook_trampoline_raw
        .type _syscall_hook_trampoline_raw, @function
_syscall_hook_trampoline_raw:
        .cfi_startproc
        .cfi_def_cfa r1, 0

        /* Save LR (return address from stub) into r11 temporarily. */
        mflr    11

        /* ELFv2 TOC setup: The stub set r12 = address of this function
           (standard ELFv2 global entry point convention for indirect calls).
           Compute r2 = .TOC. relative to the function entry point via r12.
           We use _syscall_hook_trampoline_raw (not a local label) because
           r12 points to the function entry, not to the addis instruction.
           This MUST happen before r12 is clobbered below. */
        /* Save caller's (libc's) r2 in r9 temporarily — r9 is volatile
           and will be saved in _syscall_hook_trampoline's frame. */
        mr      9, 2
        addis   2, 12, (.TOC. - _syscall_hook_trampoline_raw)@ha
        addi    2, 2, (.TOC. - _syscall_hook_trampoline_raw)@l

        /* Set instruction type flag: 0 = sc */
        li      10, 0
        /* Fall through to .Lraw_common_ppc64le */

.Lraw_common_ppc64le:
        /* At this point:
           r0  = syscall number
           r3-r8 = syscall arguments (MUST NOT be clobbered)
           r9  = caller's r2 (libc's TOC)
           r10 = instruction type flag (0=sc, 1=scv)
           r11 = return address from stub (LR)
           r2  = our TOC
        */

        /* Save inst_type flag to stub_scratch_2 in preload_thread_locals.
           We MUST NOT use the caller's red zone (e.g. -8(r1)) because
           glibc functions save non-volatile registers there before creating
           their stack frame.  The patched syscall instruction sits between
           those saves and the frame setup, so any store to the red zone
           would clobber a saved register (e.g. brk() saves r31 at -8(sp),
           and overwriting it with the inst_type flag causes a crash in
           sysmalloc which restores a corrupted mstate pointer).
           Use r12 as scratch — it was consumed by the TOC setup above. */
        lis     12, (stub_scratch_2 >> 16)
        ori     12, 12, (stub_scratch_2 & 0xFFFF)
        std     10, 0(12)

        /* Check for SYS_clone (120 on PPC64) — fall back to traced */
        cmpdi   0, 120
        beq     .Lfallback_rawsyscall_ppc64le

        /* Load preload_thread_locals base address into r12 */
        lis     12, (preload_thread_locals >> 16)
        ori     12, 12, (preload_thread_locals & 0xFFFF)

        /* Increment alt_stack_nesting_level */
        lwz     10, (alt_stack_nesting_level - preload_thread_locals)(12)
        cmpdi   10, 0
        addi    10, 10, 1
        stw     10, (alt_stack_nesting_level - preload_thread_locals)(12)

        bne     .Lnest_ppc64le

        /* First call: switch to alt-stack */
        ld      10, (syscallbuf_stub_alt_stack - preload_thread_locals)(12)
        addi    10, 10, -96
        b       .Lstackset_ppc64le

.Lnest_ppc64le:
        /* Nested call: use current stack */
        addi    10, 1, -96

.Lstackset_ppc64le:
        /* r10 = new stack pointer with 96 bytes allocated. */

        /* Save original sp */
        std     1, 40(10)
        /* Save stub return address (where to go back after hook) */
        std     11, 32(10)
        /* Save syscall number since _syscall_hook_trampoline expects it in r0 */
        std     0, 48(10)

        /* Load original LR from stub_scratch_1 and save it */
        ld      11, (stub_scratch_1 - preload_thread_locals)(12)
        std     11, 56(10)

        /* Save caller's r2 (libc's TOC, stashed in r9 earlier) */
        std     9, 64(10)

        /* Load instruction type flag from stub_scratch_2 and save
           to the new frame. */
        ld      11, (stub_scratch_2 - preload_thread_locals)(12)
        std     11, 72(10)

        /* Store backchain: ELFv2 requires offset 0 of every frame to point
           to the caller's frame.  r1 still holds the original (caller's) sp. */
        std     1, 0(10)

        /* Switch to the new stack */
        mr      1, 10

        /* Restore syscall number into r0 */
        ld      0, 48(1)

        /* Call _syscall_hook_trampoline.
           It expects: r0 = syscallno, r3-r8 = args.
           It will return the syscall result in r3.
           Note: the callee will save LR into our frame at 16(r1)
           per ELFv2 ABI. Our data is at offsets 32+ so this is safe. */
        bl      _syscall_hook_trampoline

        /* _syscall_hook_trampoline has restored all volatile registers
           (except r3 which has the return value, in Linux convention:
           negative errno on error).
           Now restore our frame state. */

        /* Store return address to stub_scratch_1 for rr breakpoint handling */
        lis     12, (stub_scratch_1 >> 16)
        ori     12, 12, (stub_scratch_1 & 0xFFFF)
        ld      11, 32(1)               /* stub return address */
        std     11, 0(12)

        /* Restore original LR */
        ld      11, 56(1)
        mtlr    11

        /* Restore caller's r2 (libc's TOC) before returning to caller */
        ld      2, 64(1)

        /* Check instruction type flag: 0=sc needs conversion, 1=scv no conversion */
        ld      10, 72(1)
        cmpdi   10, 0
        bne     .Lscv_return

        /* sc return convention: if r3 < 0, it's an error.
           Convert from Linux convention (negative errno) to sc convention
           (positive errno + CR0.SO = 1).
           If r3 >= 0, clear CR0.SO. */
        cmpdi   3, 0
        bge     .Lsc_success
        /* Error case: negate r3 to get positive errno, set CR0.SO */
        neg     3, 3
        /* Read current CR, set CR0.SO (bit 28), write back */
        mfcr    10
        oris    10, 10, 0x1000          /* set bit 28 = CR0.SO */
        mtcr    10
        b       .Lsc_done

.Lsc_success:
        /* Success: clear CR0.SO */
        mfcr    10
        rlwinm  10, 10, 0, 4, 2        /* clear bit 3 of CR (= bit 28 of 32-bit CR) */
        mtcr    10

.Lsc_done:

.Lscv_return:
        /* Restore original sp */
        ld      1, 40(1)
        .cfi_def_cfa r1, 0

_syscallbuf_final_exit_instruction:
        /* Load stub return address and branch to it */
        lis     12, (stub_scratch_1 >> 16)
        ori     12, 12, (stub_scratch_1 & 0xFFFF)
        ld      12, 0(12)
        mtctr   12
        bctr

.Lfallback_rawsyscall_ppc64le:
        /* Clone syscall: fall back to traced syscall path.
           r0 still has the syscall number, r3-r8 have args.
           r11 = return address from stub.
           r9 = caller's original r2 (libc's TOC). */

        /* Restore caller's r2 before we do anything else */
        mr      2, 9

        /* Do a traced syscall via the RR page */
        lis     12, 0x7000
        ori     12, 12, 0x0000          /* r12 = 0x70000000 = RR_PAGE_SYSCALL_TRACED */
        mtctr   12
        bctrl

        /* Store return address for rr */
        lis     12, (stub_scratch_1 >> 16)
        ori     12, 12, (stub_scratch_1 & 0xFFFF)
        std     11, 0(12)

        /* Restore LR and return via final exit */
        b       _syscallbuf_final_exit_instruction

        .cfi_endproc
        .size _syscall_hook_trampoline_raw, .-_syscall_hook_trampoline_raw

#endif /* __aarch64__ / __powerpc64__ */

        .section .note.GNU-stack,"",@progbits
