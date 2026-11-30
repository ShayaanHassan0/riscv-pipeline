#!/usr/bin/env python3
"""Find the first control-flow instruction where the RTL and the cycle model
disagree (cycle, PC, predicted next-PC, actual next-PC, predictor index).

  make test TRACE=1 BUILD=build_trace        # builds the sim with the BR trace
  python3 model/trace_diff.py bench_sort --sim build_trace/obj/sim --build-dir build_trace

With --rtl-log <file> you can diff against a saved simulator log instead.
"""
import argparse, os, re, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE); sys.path.insert(0, os.path.join(HERE, "..", "sw"))
from pipe_model import Model                      # noqa: E402
from asm import assemble, to_hex_words            # noqa: E402

PAT = re.compile(r"BR cyc=(\d+) pc=([0-9a-f]+) pred=([0-9a-f]+) act=([0-9a-f]+) mis=(\d+) idx=(\d+)")
FIELDS = ("cyc", "pc", "pred", "act", "mis", "idx")


def model_trace(src):
    m = Model(assemble(open(src).read())); m.run()
    # the RTL counter reads the cycle *before* the edge, same as r["cycles"] here
    return [(c, f"{pc:08x}", f"{pr:08x}", f"{ac:08x}", mis, idx) for c, pc, pr, ac, mis, idx in m.trace]


def rtl_trace(text):
    return [(int(c), pc, pr, ac, int(mis), int(idx)) for c, pc, pr, ac, mis, idx in PAT.findall(text)]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("test"); ap.add_argument("--sim"); ap.add_argument("--build-dir", default="build_trace")
    ap.add_argument("--rtl-log"); ap.add_argument("--context", type=int, default=4)
    a = ap.parse_args()
    src = os.path.join(HERE, "..", "sw", "tests", a.test + ".s")
    if a.rtl_log:
        text = open(a.rtl_log).read()
    else:
        os.makedirs(a.build_dir, exist_ok=True)
        hexf = os.path.join(a.build_dir, a.test + ".hex")
        with open(hexf, "w") as f:
            f.writelines(f"{w:08x}\n" for w in to_hex_words(assemble(open(src).read())))
        text = subprocess.run(a.sim.split() + [f"+PROG={hexf}"], capture_output=True, text=True).stdout
    r, m = rtl_trace(text), model_trace(src)
    print(f"{a.test}: RTL {len(r)} control-flow events, model {len(m)}; "
          f"RTL mispredicts {sum(x[4] for x in r)}, model {sum(x[4] for x in m)}")
    for i in range(min(len(r), len(m))):
        if r[i] != m[i]:
            print(f"\nFIRST MISMATCH at event #{i}")
            for j in range(max(0, i - a.context), min(len(r), len(m), i + 2)):
                mark = ">>" if j == i else "  "
                print(f"{mark} RTL   " + " ".join(f"{k}={v}" for k, v in zip(FIELDS, r[j])))
                print(f"{mark} model " + " ".join(f"{k}={v}" for k, v in zip(FIELDS, m[j])))
            return 1
    print("traces identical" if len(r) == len(m) else "common prefix identical, lengths differ")
    return 0 if len(r) == len(m) else 1


if __name__ == "__main__":
    sys.exit(main())
