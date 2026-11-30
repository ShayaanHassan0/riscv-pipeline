# Bubble sort of 64 pseudo-random words (xorshift32), then verify and checksum.
# Branch-heavy (data-dependent compare/swap) and load/store-heavy.
# Result: a0 = checksum of sorted array, a1 = 1 if sorted, a2 = count of swaps.
    li   sp, 0xF000
    li   s0, 0x2000         # array base
    li   s1, 64             # N
    li   t0, 0x2545F491     # xorshift32 state (non-zero)
    li   t1, 0
gen:
    slli t2, t0, 13
    xor  t0, t0, t2
    srli t2, t0, 17
    xor  t0, t0, t2
    slli t2, t0, 5
    xor  t0, t0, t2
    andi t3, t0, 0x7FF      # keep values small and positive
    slli t4, t1, 2
    add  t4, t4, s0
    sw   t3, 0(t4)
    addi t1, t1, 1
    blt  t1, s1, gen
    # ---- bubble sort
    li   a2, 0              # swap counter
    addi s2, s1, -1         # outer limit
outer:
    li   t1, 0              # j
    mv   t5, s0             # pointer
inner:
    lw   t2, 0(t5)
    lw   t3, 4(t5)
    ble  t2, t3, noswap
    sw   t3, 0(t5)
    sw   t2, 4(t5)
    addi a2, a2, 1
noswap:
    addi t5, t5, 4
    addi t1, t1, 1
    blt  t1, s2, inner
    addi s2, s2, -1
    bgtz s2, outer
    # ---- verify sorted + checksum
    li   a1, 1
    li   a0, 0
    li   t1, 0
    addi s3, s1, -1
chk:
    slli t4, t1, 2
    add  t4, t4, s0
    lw   t2, 0(t4)
    lw   t3, 4(t4)
    bleu t2, t3, okp
    li   a1, 0
okp:
    add  a0, a0, t2
    slli t6, a0, 1          # mix so order matters a little
    xor  a0, a0, t6
    addi t1, t1, 1
    blt  t1, s3, chk
    ecall
