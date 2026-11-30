#!/usr/bin/env python3
"""Validate the assembler + ISS (the golden model) against independent Python
reference implementations of each test program. Run this before trusting any
RTL result: if the oracle is wrong, a passing RTL run means nothing."""
import os
import struct
import sys

from asm import assemble
from iss import ISS

HERE = os.path.dirname(os.path.abspath(__file__))
M = 0xFFFFFFFF
fails = 0


def run(name):
    img = assemble(open(os.path.join(HERE, "tests", name + ".s")).read())
    return ISS(img).run()


def expect(label, got, want):
    global fails
    ok = got == want
    fails += not ok
    print(f"  {'ok  ' if ok else 'FAIL'} {label}: got {got:#x} want {want:#x}")


def s32(v):
    v &= M
    return v - (1 << 32) if v >> 31 else v


# ---------------------------------------------------------------- t_alu
print("t_alu")
m = run("t_alu")
t0, t1, t6 = 0x12345678, 0x9ABCDEF0, 0x80000000
ref = {
    "a0": (t0 + t1) & M, "a1": (t0 - t1) & M, "a2": (t0 << (t1 & 31)) & M,
    "a3": int(s32(t0) < s32(t1)), "a4": int(t0 < t1), "a5": t0 ^ t1,
    "a6": t1 >> (t0 & 31), "a7": (s32(t1) >> (t0 & 31)) & M,
    "s2": t0 | t1, "s3": t0 & t1, "s4": (t0 - 1) & M,
    "s5": int(s32(t1) < -1), "s6": int(t1 < M), "s7": t0 ^ 0x7FF,
    "s8": t1 | 0xFFFFFF00, "s9": t1 & 0x0F0, "s10": (t0 << 31) & M,
    "s11": t1 >> 31, "t2": (s32(t1) >> 31) & M, "t3": (s32(t1) >> 4) & M,
    "t4": 0xABCDE000, "gp": int(s32(t6) < 0), "tp": int(0 < t6),
    "ra": (-t6) & M, "sp": (s32(t6) >> (t0 & 31)) & M, "s0": t0, "s1": t1,
}
abi = "zero ra sp gp tp t0 t1 t2 s0 s1 a0 a1 a2 a3 a4 a5 a6 a7 s2 s3 s4 s5 s6 s7 s8 s9 s10 s11 t3 t4 t5 t6".split()
for r, v in ref.items():
    expect(r, m.x[abi.index(r)], v)
# auipc t5, 1 sits at its own address: position of that instruction * known layout
img = assemble(open(os.path.join(HERE, "tests", "t_alu.s")).read())
# find the auipc word and its address
for a in range(0, len(img), 4):
    w = int.from_bytes(img[a:a + 4], "little")
    if w & 0x7F == 0x17:
        expect("t5 (auipc)", m.x[abi.index("t5")], (a + 0x1000) & M)

# ---------------------------------------------------------------- t_branches
print("t_branches")
m = run("t_branches")
expect("s0 (taken-path witnesses)", m.x[8], 7)
expect("a0 (100 loops * 3)", m.x[10], 300)
expect("a1 (12 * 45)", m.x[11], 540)
expect("a2 (32*7 + 32*1)", m.x[12], 256)
expect("s1 (11+11+22+22)", m.x[9], 66)
expect("s2", m.x[18], 1)
expect("s3", m.x[19], 1)
expect("s11 (must be 0: never reached 'bad')", m.x[27], 0)

# ---------------------------------------------------------------- t_loadstore
print("t_loadstore")
m = run("t_loadstore")
w = bytearray(struct.pack("<I", 0x8081FF7F))
sb = lambda v: v - 256 if v & 0x80 else v
sh = lambda v: v - 65536 if v & 0x8000 else v
expect("a0 lb 0", m.x[10], sb(w[0]) & M)
expect("a1 lb 1", m.x[11], sb(w[1]) & M)
expect("a2 lb 2", m.x[12], sb(w[2]) & M)
expect("a3 lb 3", m.x[13], sb(w[3]) & M)
expect("a4 lbu 1", m.x[14], w[1])
expect("a5 lbu 3", m.x[15], w[3])
expect("a6 lh 0", m.x[16], sh(w[0] | w[1] << 8) & M)
expect("a7 lh 2", m.x[17], sh(w[2] | w[3] << 8) & M)
expect("s2 lhu 0", m.x[18], w[0] | w[1] << 8)
expect("s3 lhu 2", m.x[19], w[2] | w[3] << 8)
w[1] = 0xAA
expect("s4 sb merge", m.x[20], struct.unpack("<I", w)[0])
w[3] = 0x5B
expect("s5 sb merge", m.x[21], struct.unpack("<I", w)[0])
w[2:4] = struct.pack("<H", 0x1234)
expect("s6 sh merge", m.x[22], struct.unpack("<I", w)[0])
w[0:2] = struct.pack("<H", 0xBEEF)
expect("s7 sh merge", m.x[23], struct.unpack("<I", w)[0])
w[0] = 0
w[2] = 0xEF
expect("s8 sb merge", m.x[24], struct.unpack("<I", w)[0])
expect("s9  (sw -4(s1))", m.x[25], 0x01020304)
expect("s10 (sw 4(s1))", m.x[26], 0x01020304)
expect("s11 lb -1(s1)", m.x[27], 0x01)
expect("t3 lbu", m.x[28], 0x04)
expect("t4 lhu", m.x[29], 0x0102)
expect("t6 store->load", m.x[31], 0xCAFEBABE)

# ---------------------------------------------------------------- t_hazards
print("t_hazards")
m = run("t_hazards")
t0 = 1; t1 = t0 + 1; t2 = t1 + 1; t3 = t2 + t1; t4 = t3 + t2; t5 = t4 + t4; t6 = t5 + 1
a0 = t6 + t5; a1 = a0 + t6; a2 = a1 + a0
expect("a0", m.x[10], a0); expect("a1", m.x[11], a1); expect("a2", m.x[12], a2)
expect("a3 (x0+x0)", m.x[13], 0)
expect("a4 (x0 stays 0)", m.x[14], a2)
expect("a5", m.x[15], 0x11223344)
expect("a6", m.x[16], 0x11223345)
expect("s2", m.x[18], (0x11223344 * 2) & M)
expect("s5", m.x[21], (0x11223344 * 2) & M)
expect("s10", m.x[26], (0xAAAA5555 + 0x00FF00FF) & M)
expect("t2 untouched (branch taken, no 0xBAD)", m.x[7], t2)
expect("t4 untouched (branch taken, no 0xBAD)", m.x[29], t4)

# ---------------------------------------------------------------- benchmarks
print("bench_fib")
m = run("bench_fib")
fib = lambda n: n if n < 2 else fib(n - 1) + fib(n - 2)
expect("s0 fib(15)", m.x[8], fib(15)); expect("s1 fib(12)", m.x[9], fib(12))

print("bench_sieve")
m = run("bench_sieve")
primes = [p for p in range(2, 2000) if all(p % d for d in range(2, int(p ** 0.5) + 1))]
expect("a0 prime count", m.x[10], len(primes))

print("bench_sort")
m = run("bench_sort")
x, arr = 0x2545F491, []
for _ in range(64):
    x ^= (x << 13) & M; x ^= x >> 17; x ^= (x << 5) & M
    arr.append(x & 0x7FF)
inv = sum(1 for i in range(64) for j in range(i + 1, 64) if arr[i] > arr[j])
srt = sorted(arr)
acc = 0
for i in range(63):                       # checksum loop runs N-1 times
    acc = (acc + srt[i]) & M
    acc ^= (acc << 1) & M
expect("a1 sorted flag", m.x[11], 1)
expect("a2 swap count == inversions", m.x[12], inv)
expect("a0 checksum", m.x[10], acc)

print("bench_matmul")
m = run("bench_matmul")
A = [[(i * 3 + j) & 15 for j in range(8)] for i in range(8)]
B = [[(i + j * 5) & 15 for j in range(8)] for i in range(8)]
C = [[sum(A[i][k] * B[k][j] for k in range(8)) for j in range(8)] for i in range(8)]
acc = 0
for v in [C[i][j] for i in range(8) for j in range(8)]:
    acc = (acc + v) & M
    acc ^= (acc << 3) & M
expect("a0 checksum", m.x[10], acc)

print("bench_stream")
m = run("bench_stream")
vals = [(7 * i) & M for i in range(3072)]
expect("a0 stride 4", m.x[10], sum(vals) & M)
expect("a1 stride 16", m.x[11], sum(vals[::4]) & M)
expect("a2 stride 64", m.x[12], sum(vals[::16]) & M)

print("t_cache")
m = run("t_cache")
a0 = sum(2 * (100 + k) for k in range(8))
expect("a0 phase-2 checksum", m.x[10], a0)
a1 = sum((100 + k + 1000) + (100 + k + (k << 8)) for k in range(8))   # sb k at byte 5 -> +k<<8 in 2nd word
expect("a1 phase-4 checksum", m.x[11], a1)
vals = [1 + 3 * i for i in range(2048)]
expect("a2 sweep checksum", m.x[12], sum(vals) & M)

print()
print("SELFTEST", "PASS" if fails == 0 else f"FAIL ({fails} mismatches)")
sys.exit(1 if fails else 0)
