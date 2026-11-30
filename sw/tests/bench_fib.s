# Recursive Fibonacci: fib(15) = 610. Heavy on call/return (JAL/JALR), stack
# loads/stores, and load-use hazards on restored registers.
    li   sp, 0xF000
    li   a0, 15
    call fib
    mv   s0, a0             # s0 = 610
    # second run with a different argument to reuse trained predictors
    li   a0, 12
    call fib
    mv   s1, a0             # s1 = 144
    ecall

fib:
    li   t0, 2
    blt  a0, t0, base
    addi sp, sp, -12
    sw   ra, 8(sp)
    sw   s2, 4(sp)
    sw   a0, 0(sp)
    addi a0, a0, -1
    call fib
    mv   s2, a0             # fib(n-1)
    lw   a0, 0(sp)
    addi a0, a0, -2
    call fib
    add  a0, a0, s2
    lw   ra, 8(sp)
    lw   s2, 4(sp)
    addi sp, sp, 12
    ret
base:
    ret
