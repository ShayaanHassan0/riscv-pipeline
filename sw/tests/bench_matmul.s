# 8x8 integer matrix multiply C = A*B using a software shift-add multiply
# subroutine (RV32I has no MUL). Checks C via a running checksum in a0.
# A[i][j] = (i*3 + j) & 15 ,  B[i][j] = (i + j*5) & 15 (generated with adds).
    li   sp, 0xF000
    li   s0, 0x2000         # A
    li   s1, 0x2100         # B
    li   s2, 0x2200         # C
    li   s3, 8
    # ---- build A and B
    li   t0, 0              # i
gi: li   t1, 0              # j
gj: slli t2, t0, 1
    add  t2, t2, t0         # 3*i
    add  t2, t2, t1
    andi t2, t2, 15
    slli t3, t0, 3
    add  t3, t3, t1
    slli t3, t3, 2          # (i*8+j)*4
    add  t4, t3, s0
    sw   t2, 0(t4)
    slli t5, t1, 2
    add  t5, t5, t1         # 5*j
    add  t5, t5, t0
    andi t5, t5, 15
    add  t4, t3, s1
    sw   t5, 0(t4)
    addi t1, t1, 1
    blt  t1, s3, gj
    addi t0, t0, 1
    blt  t0, s3, gi
    # ---- C = A * B
    li   s4, 0              # i
mi: li   s5, 0              # j
mj: li   s6, 0              # k
    li   s7, 0              # acc
mk: slli t0, s4, 3
    add  t0, t0, s6
    slli t0, t0, 2
    add  t0, t0, s0
    lw   a0, 0(t0)          # A[i][k]
    slli t1, s6, 3
    add  t1, t1, s5
    slli t1, t1, 2
    add  t1, t1, s1
    lw   a1, 0(t1)          # B[k][j]
    call mul
    add  s7, s7, a0
    addi s6, s6, 1
    blt  s6, s3, mk
    slli t0, s4, 3
    add  t0, t0, s5
    slli t0, t0, 2
    add  t0, t0, s2
    sw   s7, 0(t0)
    addi s5, s5, 1
    blt  s5, s3, mj
    addi s4, s4, 1
    blt  s4, s3, mi
    # ---- checksum of C
    li   a0, 0
    li   t0, 0
    li   t1, 64
cs: slli t2, t0, 2
    add  t2, t2, s2
    lw   t3, 0(t2)
    add  a0, a0, t3
    slli t4, a0, 3
    xor  a0, a0, t4
    addi t0, t0, 1
    blt  t0, t1, cs
    ecall

# a0 = a0 * a1 (unsigned shift-add), clobbers t0-t2
mul:
    li   t0, 0
mloop:
    beqz a1, mdone
    andi t1, a1, 1
    beqz t1, mskip
    add  t0, t0, a0
mskip:
    slli a0, a0, 1
    srli a1, a1, 1
    j    mloop
mdone:
    mv   a0, t0
    ret
