
    .section .text
    .globl _start
    .option norvc

    # Expected trap registers: s1=mcause, s2=mepc, s3=mtval, s4=resume PC.
    .macro expect cause, pc, resume
    li s1, \cause
    la s2, \pc
    la s4, \resume
    li s3, 0
    .endm

_start:
    la t0, trap
    csrw mtvec, t0
    csrsi mstatus, 8
    li s5, 0
    li s6, 0x60010000
    li s7, 0x40010000
    li s8, 0x40005000
    li s10, 123
    li s11, 42

    csrwi mscratch, 5
    csrrsi t0, mscratch, 2
    li t1, 5
    bne t0, t1, fail
    csrrci t0, mscratch, 4
    li t1, 7
    bne t0, t1, fail
    csrrw t0, mscratch, t1
    li t1, 3
    bne t0, t1, fail
    li t0, 43
    csrw mcycleh, t0
    csrr t1, mcycleh
    bne t0, t1, fail

    # A branch whose condition is false falls through even with an odd halfword target.
    .word 0x00001163       # bne zero, zero, +2
    expect 0, .Lbeq, .Lafter_beq
    addi s3, s2, 2
.Lbeq:
    .word 0x00000163       # beq zero, zero, +2
    j fail
.Lafter_beq:
    expect 0, .Ljal, .Lafter_jal
    addi s3, s2, 2
.Ljal:
    .word 0x00200d6f       # jal s10, +2
    j fail
.Lafter_jal:
    expect 0, .Ljalr, .Lafter_jalr
    addi t0, s4, 3
    addi s3, s4, 2
.Ljalr:
    jalr s10, 0(t0)
    j fail
.Lafter_jalr:
    la t0, .Lodd_target
    ori t0, t0, 1
    jalr t1, 0(t0)
.Llink:
    j fail
.Lodd_target:
    la t0, .Llink
    bne t0, t1, fail

    expect 11, .Lecall, .Lafter_ecall
.Lecall:
    ecall
    j fail
.Lafter_ecall:
    expect 3, .Lebreak, .Lafter_ebreak
.Lebreak:
    ebreak
    j fail
.Lafter_ebreak:
    expect 2, .Lillegal, .Lafter_illegal
    li s3, -1
.Lillegal:
    .word 0xffffffff
    j fail
.Lafter_illegal:
    expect 2, .Lcsr, .Lafter_csr
    li s3, 0xfff02d73
.Lcsr:
    csrr s10, 0xfff
    j fail
.Lafter_csr:
    li t0, 123
    bne s10, t0, fail

    # Wait for an older failing read while a younger ALU result is pending.
    expect 5, .Lread_fault, .Lafter_read_fault
    mv s3, s6
.Lread_fault:
    lw s10, 0(s6)
    addi s11, zero, 77
    j fail
.Lafter_read_fault:
    li t0, 123
    bne s10, t0, fail
    li t0, 42
    bne s11, t0, fail
    lw t0, 0(s6)
    li t1, 0x5b12c980
    bne t0, t1, fail

    # Finish an older split transfer with an error, discard its LSU queue, then retry.
    expect 5, .Lsplit_fault, .Lafter_split_fault
    addi s3, s6, 32
.Lsplit_fault:
    lw s10, 31(s6)
    j fail
.Lafter_split_fault:
    li t0, 123
    bne s10, t0, fail
    lw t0, 31(s6)
    li t1, 0x34567800
    bne t0, t1, fail

    # Fail the first writeback, inspect the dirty data in the handler, then retry.
    li t0, 222
    sw t0, 0(s6)
    expect 24, .Lfence_fault, .Lfence_fault
    mv s3, s6
    li s9, 222
.Lfence_fault:
    fence.i
    li t0, 0x60014000
    lw t1, 0(t0)
    li t0, 0x60018000
    lw t1, 0(t0)
    lw t0, 0(s6)
    bne t0, s9, fail

    # Single-line maintenance uses the same failure and retry contract.
    li s9, 223
    sw s9, 0(s6)
    expect 7, .Lcbo_fault, .Lcbo_fault
    mv s3, s6
.Lcbo_fault:
    cbo.clean 0(s6)

    # A failed store's line fill raises store access fault.
    expect 7, .Lstore_fault, .Lafter_store_fault
    addi s3, s6, 256
.Lstore_fault:
    sw s9, 256(s6)
    j fail
.Lafter_store_fault:
    lw t0, 256(s6)
    bnez t0, fail

    li t0, 0xd8
    sb t0, 0(s7)
    lw t1, 0(s7)
    li t2, 0x123456d8
    bne t1, t2, fail
    li t0, 0x36a7
    sh t0, 2(s7)
    lw t1, 0(s7)
    li t2, 0x36a756d8
    bne t1, t2, fail
    li t0, 0xab
    sb t0, 1(s7)
    sb t0, 2(s7)
    sb t0, 3(s7)
    lw t1, 0(s7)
    li t2, 0xabababd8
    bne t1, t2, fail
    li t0, 0x8bee
    sh t0, 0(s7)
    lw t1, 0(s7)
    li t2, 0xabab8bee
    bne t1, t2, fail
    li t0, 0x89abcdef
    sw t0, 0(s7)
    lw t1, 0(s7)
    bne t0, t1, fail

    expect 7, .Luart_fault, .Lafter_uart_fault
    addi s3, s8, 4
.Luart_fault:
    sb t0, 4(s8)
    j fail
.Lafter_uart_fault:
    sw t0, 4(s8)

    expect 7, .Lmmio_store_fault, .Lafter_mmio_store_fault
    addi s3, s7, 4
.Lmmio_store_fault:
    sw t0, 4(s7)
    j fail
.Lafter_mmio_store_fault:
    expect 5, .Lmmio_load_fault, .Lafter_mmio_load_fault
    addi s3, s7, 4
.Lmmio_load_fault:
    lw s10, 4(s7)
    j fail
.Lafter_mmio_load_fault:
    li t0, 123
    bne s10, t0, fail
    lw t1, 0(s7)
    li t0, 0x89abcdef
    bne t0, t1, fail

    csrr t0, mstatus
    andi t0, t0, 0x88
    li t1, 0x88
    bne t0, t1, fail
    li t0, 15
    bne t0, s5, fail
    li t6, 1
    j .

    .align 2
trap:
    csrr t0, mcause
    bne t0, s1, fail
    csrr t1, mepc
    bne t1, s2, fail
    csrr t1, mtval
    bne t1, s3, fail
    csrr t1, mstatus
    andi t1, t1, 0x88
    li t2, 0x80
    bne t1, t2, fail
    li t1, 24
    bne t0, t1, .Lresume_trap
    lw t1, 0(s6)
    bne t1, s9, fail
.Lresume_trap:
    addi s5, s5, 1
    csrw mepc, s4
    mret

fail:
    li t6, -1
    j .
