# Cache stress: addresses 4 KB apart alias to the same index in any L1 of
# up to 4 KB, forcing conflict misses, dirty evictions (write-backs) and
# refills; then a sweep over an 8 KB region (bigger than the L1).
    li   s0, 0x2000         # base
    li   s1, 0x1000         # stride
    li   s2, 8              # number of aliasing lines
    # ---- phase 1: dirty each aliasing line
    li   t0, 0
p1: slli t1, t0, 12
    add  t1, t1, s0
    addi t2, t0, 100
    sw   t2, 0(t1)
    sw   t2, 4(t1)
    addi t0, t0, 1
    blt  t0, s2, p1
    # ---- phase 2: read all back (evicts the dirty lines), checksum
    li   a0, 0
    li   t0, 0
p2: slli t1, t0, 12
    add  t1, t1, s0
    lw   t2, 0(t1)
    lw   t3, 4(t1)
    add  a0, a0, t2
    add  a0, a0, t3
    addi t0, t0, 1
    blt  t0, s2, p2
    # ---- phase 3: modify and read again (dirty after refill)
    li   t0, 0
p3: slli t1, t0, 12
    add  t1, t1, s0
    lw   t2, 0(t1)
    addi t2, t2, 1000
    sw   t2, 0(t1)
    lb   t3, 5(t1)
    sb   t0, 5(t1)
    addi t0, t0, 1
    blt  t0, s2, p3
    li   a1, 0
    li   t0, 0
p4: slli t1, t0, 12
    add  t1, t1, s0
    lw   t2, 0(t1)
    lw   t3, 4(t1)
    add  a1, a1, t2
    add  a1, a1, t3
    addi t0, t0, 1
    blt  t0, s2, p4
    # ---- phase 5: sequential write+read sweep over 8 KB (spatial locality)
    li   t0, 0x4000
    li   t1, 0x6000
    li   t2, 1
p5: sw   t2, 0(t0)
    addi t2, t2, 3
    addi t0, t0, 4
    blt  t0, t1, p5
    li   t0, 0x4000
    li   a2, 0
p6: lw   t3, 0(t0)
    add  a2, a2, t3
    addi t0, t0, 4
    blt  t0, t1, p6
    ecall
