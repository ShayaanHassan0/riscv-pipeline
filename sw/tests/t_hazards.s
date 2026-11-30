# Back-to-back dependencies at distance 1, 2, 3, 4; load-use stalls; store
# data produced by a load; writes to x0; both operands forwarded.
    li   t0, 1
    addi t1, t0, 1          # dist 1 (EX/MEM fwd)
    addi t2, t1, 1
    add  t3, t2, t1         # rs1 dist 1, rs2 dist 2
    add  t4, t3, t2         # rs1 dist 1, rs2 dist 2
    add  t5, t4, t4         # same reg on both ports
    addi t6, t5, 1
    nop
    add  a0, t6, t5         # dist 2 and dist 3 (MEM/WB fwd + regfile bypass)
    nop
    nop
    add  a1, a0, t6         # dist 3 (WB->ID bypass)
    nop
    nop
    nop
    add  a2, a1, a0         # dist 4 (plain regfile read)
    # --- x0 must stay zero and never forward
    addi x0, x0, 5
    add  a3, x0, x0
    addi x0, a2, 7
    add  a4, x0, a2
    # --- load-use
    la   s0, buf
    li   s1, 0x11223344
    sw   s1, 0(s0)
    lw   a5, 0(s0)
    addi a6, a5, 1          # load-use (1 bubble)
    lw   a7, 0(s0)
    nop
    add  s2, a7, a7         # load dist 2
    lw   s3, 0(s0)
    sw   s3, 4(s0)          # store data comes straight from a load
    lw   s4, 4(s0)
    add  s5, s4, s3
    # --- consecutive loads feeding each other
    la   s6, ptr
    lw   s7, 0(s6)          # s7 = &buf2
    lw   s8, 0(s7)          # dependent load (load-use on address)
    lw   s9, 4(s7)
    add  s10, s8, s9
    # --- ALU result used as load address immediately
    addi s11, s0, 4
    lw   t0, 0(s11)
    # --- branch operand straight from a load and from an ALU op
    lw   t1, 0(s0)
    beq  t1, s1, ok1        # load-use into branch compare
    li   t2, 0xBAD
ok1:
    addi t3, x0, 5
    bne  t3, x0, ok2        # operand from previous instruction
    li   t4, 0xBAD
ok2:
    ecall
buf:  .word 0, 0, 0, 0
ptr:  .word buf2
buf2: .word 0xAAAA5555, 0x00FF00FF, 0, 0
