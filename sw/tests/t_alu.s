# Exercise every ALU operation (reg-reg and reg-imm), shifts by >= 16,
# signed/unsigned compares with negatives, LUI/AUIPC.  All results stay in
# registers so the testbench compares them against the ISS.
    li   t0, 0x12345678
    li   t1, 0x9abcdef0
    add  a0, t0, t1
    sub  a1, t0, t1
    sll  a2, t0, t1          # shift amount = t1[4:0] = 0x10
    slt  a3, t0, t1          # signed:   positive < negative -> 0
    sltu a4, t0, t1          # unsigned: 0x1234.. < 0x9abc.. -> 1
    xor  a5, t0, t1
    srl  a6, t1, t0          # shift amount = t0[4:0] = 0x18
    sra  a7, t1, t0          # arithmetic, sign bit set
    or   s2, t0, t1
    and  s3, t0, t1
    addi s4, t0, -1
    slti s5, t1, -1          # t1 negative but < -1 ?
    sltiu s6, t1, -1         # unsigned compare against 0xFFFFFFFF
    xori s7, t0, 0x7ff
    ori  s8, t1, -256
    andi s9, t1, 0x0f0
    slli s10, t0, 31
    srli s11, t1, 31
    srai t2, t1, 31
    srai t3, t1, 4
    lui  t4, 0xABCDE
    auipc t5, 0x1
    li   t6, 0x80000000
    slt  gp, t6, x0          # INT_MIN < 0
    sltu tp, x0, t6          # 0 < 0x80000000 unsigned
    sub  ra, x0, t6          # -INT_MIN wraps to INT_MIN
    sra  sp, t6, t0          # arithmetic shift of INT_MIN
    sll  s0, t0, x0          # shift by 0
    srl  s1, t1, x0
    ecall
