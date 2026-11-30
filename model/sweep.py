#!/usr/bin/env python3
"""Design-space exploration with the cycle model (seconds, no HDL tools).
Usage: python3 model/sweep.py [bench_sort bench_fib ...]"""
import os, sys
from pipe_model import run_program
D = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sw", "tests")
names = sys.argv[1:] or ["bench_sort", "bench_fib", "bench_matmul", "bench_sieve", "bench_stream"]
def cpi(n, **kw):
    m, _, e = run_program(os.path.join(D, n + ".s"), **kw)
    assert not e, (n, kw, e)
    s = m.stats(); return s["cycles"] / s["instret"], s
print("== branch predictor ablation (CPI)")
for n in names:
    a, sa = cpi(n, bp_mode=0); b, sb = cpi(n, bp_mode=1)
    print(f"{n:14s} static-not-taken {a:5.2f} (mispred {sa['mispred']:5d})  gshare+BTB {b:5.2f} (mispred {sb['mispred']:5d})")
print("\n== D-cache size sweep (CPI), lines x 16 B")
for n in names:
    print(f"{n:14s} " + "  ".join(f"{l*16:5d}B:{cpi(n, dc_lines=l)[0]:5.2f}" for l in (4, 16, 64, 256)))
print("\n== main-memory latency sweep (CPI)")
for n in names:
    print(f"{n:14s} " + "  ".join(f"L={L:2d}:{cpi(n, mem_latency=L)[0]:5.2f}" for L in (2, 8, 20, 50)))
