# Sieve of Eratosthenes up to 2000 using a byte array (SB / LBU). a0 = number
# of primes below 2000 (= 303). Strided stores stress the D-cache.
    li   s0, 0x2000         # flags (1 byte each)
    li   s1, 2000
    li   t0, 0
init:
    add  t1, s0, t0
    li   t2, 1
    sb   t2, 0(t1)
    addi t0, t0, 1
    blt  t0, s1, init
    li   t0, 2
sv: add  t1, s0, t0
    lbu  t2, 0(t1)
    beqz t2, snext
    add  t3, t0, t0         # first multiple = 2p
mark:
    bge  t3, s1, snext
    add  t4, s0, t3
    sb   x0, 0(t4)
    add  t3, t3, t0
    j    mark
snext:
    addi t0, t0, 1
    blt  t0, s1, sv
    # count primes
    li   a0, 0
    li   t0, 2
cnt:
    add  t1, s0, t0
    lbu  t2, 0(t1)
    add  a0, a0, t2
    addi t0, t0, 1
    blt  t0, s1, cnt
    ecall
