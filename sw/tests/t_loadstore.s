# Byte / halfword / word loads and stores, sign and zero extension, every
# byte lane, partial-word merges through the write-back D-cache.
    la   s0, buf
    li   t0, 0x8081FF7F
    sw   t0, 0(s0)
    lb   a0, 0(s0)          # 0x7F
    lb   a1, 1(s0)          # 0xFF -> -1
    lb   a2, 2(s0)          # 0x81 -> sign-extended
    lb   a3, 3(s0)          # 0x80 -> sign-extended
    lbu  a4, 1(s0)
    lbu  a5, 3(s0)
    lh   a6, 0(s0)          # 0xFF7F -> negative
    lh   a7, 2(s0)          # 0x8081 -> negative
    lhu  s2, 0(s0)
    lhu  s3, 2(s0)
    # partial stores merging into an existing word
    li   t1, 0xAA
    sb   t1, 1(s0)
    lw   s4, 0(s0)
    li   t1, 0x5B
    sb   t1, 3(s0)
    lw   s5, 0(s0)
    li   t1, 0x1234
    sh   t1, 2(s0)
    lw   s6, 0(s0)
    li   t1, 0xBEEF
    sh   t1, 0(s0)
    lw   s7, 0(s0)
    sb   x0, 0(s0)
    sb   t1, 2(s0)
    lw   s8, 0(s0)
    # negative offsets and offsets in later words of the same line
    addi s1, s0, 16
    li   t2, 0x01020304
    sw   t2, -4(s1)
    sw   t2, 4(s1)
    sw   t2, 8(s1)
    lw   s9, 12(s0)
    lw   s10, 20(s0)
    lb   s11, -1(s1)        # top byte of word at 12 -> 0x01
    lbu  t3, 20(s0)
    lhu  t4, 22(s0)
    # store then immediately load the same address
    li   t5, 0xCAFEBABE
    sw   t5, 32(s0)
    lw   t6, 32(s0)
    ecall
buf: .space 64
