# Streaming reduction over a 12 KB array (larger than the 1 KB L1) three
# times with different strides: shows capacity misses and spatial locality.
    li   s0, 0x2000
    li   s1, 0x2000 + 12288
    # fill: a[i] = i * 7 (built with adds)
    li   t0, 0
    mv   t1, s0
fl: sw   t0, 0(t1)
    addi t0, t0, 7
    addi t1, t1, 4
    blt  t1, s1, fl
    li   a0, 0              # stride 4  bytes (every word)
    mv   t1, s0
s1l: lw  t2, 0(t1)
    add  a0, a0, t2
    addi t1, t1, 4
    blt  t1, s1, s1l
    li   a1, 0              # stride 16 bytes (one word per line)
    mv   t1, s0
s2l: lw  t2, 0(t1)
    add  a1, a1, t2
    addi t1, t1, 16
    blt  t1, s1, s2l
    li   a2, 0              # stride 64 bytes
    mv   t1, s0
s3l: lw  t2, 0(t1)
    add  a2, a2, t2
    addi t1, t1, 64
    blt  t1, s1, s3l
    ecall
