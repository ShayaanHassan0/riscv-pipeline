# Every branch type taken and not-taken, loops, nested loops, forward/backward
# jumps, JAL/JALR with link, call/return, jump-to-next, back-to-back branches.
    li   s0, 0              # taken-path witness counter
    li   t0, 5
    li   t1, -3
    li   t2, 5
    # ---- not-taken then taken for each type
    beq  t0, t1, bad
    bne  t0, t2, bad
    blt  t0, t1, bad
    bge  t1, t0, bad
    bltu t1, t0, bad        # -3 is huge unsigned -> not less
    bgeu t0, t1, bad
    beq  t0, t2, c1
    j    bad
c1: addi s0, s0, 1
    bne  t0, t1, c2
    j    bad
c2: addi s0, s0, 1
    blt  t1, t0, c3
    j    bad
c3: addi s0, s0, 1
    bge  t0, t1, c4
    j    bad
c4: addi s0, s0, 1
    bltu t0, t1, c5
    j    bad
c5: addi s0, s0, 1
    bgeu t1, t0, c6
    j    bad
c6: addi s0, s0, 1
    bge  t0, t2, c7         # equal -> taken
    j    bad
c7: addi s0, s0, 1
    # ---- simple counting loop (backward branch, taken 99 times)
    li   a0, 0
    li   t3, 100
l1: addi a0, a0, 3
    addi t3, t3, -1
    bnez t3, l1
    # ---- nested loops
    li   a1, 0
    li   t3, 12
n1: li   t4, 9
n2: add  a1, a1, t4
    addi t4, t4, -1
    bgtz t4, n2
    addi t3, t3, -1
    bnez t3, n1
    # ---- data-dependent, alternating pattern (hard for simple predictors)
    li   a2, 0
    li   t3, 64
    li   t4, 0
n3: andi t5, t3, 1
    beqz t5, skip
    addi a2, a2, 7
    j    cont
skip:
    addi a2, a2, 1
cont:
    addi t3, t3, -1
    bnez t3, n3
    # ---- jal/jalr and link register
    jal  ra, f1
    addi s1, a3, 0
    call f1
    add  s1, s1, a3
    la   t6, f2
    jalr ra, 0(t6)
    add  s1, s1, a4
    jalr ra, t6, 0          # three-operand form (links into ra, returns here)
    add  s1, s1, a4
    j    skipf
f1: li   a3, 11
    ret
f2: li   a4, 22
    jr   ra
skipf:
    # ---- jump to the very next instruction, back-to-back jumps
    j    nx
nx: j    nx2
nx2: addi s2, x0, 1
    # ---- taken branch immediately after a load
    la   t6, v
    lw   t5, 0(t6)
    bnez t5, fine
    j    bad
fine:
    addi s3, x0, 1
    j    done
bad:
    li   s11, 0xDEAD
done:
    ecall
v:  .word 1
