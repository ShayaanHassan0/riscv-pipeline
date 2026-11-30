#!/usr/bin/env python3
"""Assemble each test, compute the ISS reference, run the RTL simulation and
report PASS/FAIL plus performance statistics."""
import argparse, csv, glob, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from asm import assemble, to_hex_words   # noqa: E402
from iss import ISS, write_expect        # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sim", required=True, help="simulator command, e.g. build/obj/sim")
    ap.add_argument("--build-dir", default="build")
    ap.add_argument("--only", default="", help="substring filter on test names (e.g. bench)")
    ap.add_argument("--csv", default="")
    a = ap.parse_args()

    os.makedirs(a.build_dir, exist_ok=True)
    tests = [p for p in sorted(glob.glob(os.path.join(HERE, "tests", "*.s"))) if a.only in os.path.basename(p)]
    rows, failed = [], 0
    hdr = f"{'test':16s} {'result':7s} {'cycles':>8s} {'instret':>8s} {'CPI':>5s} {'br-acc':>7s} {'I$ hit':>7s} {'D$ hit':>7s}"
    print(hdr); print("-" * len(hdr))
    for p in tests:
        name = os.path.splitext(os.path.basename(p))[0]
        img = assemble(open(p).read())
        hexf, expf = (os.path.join(a.build_dir, name + e) for e in (".hex", ".exp"))
        with open(hexf, "w") as f:
            f.writelines(f"{w:08x}\n" for w in to_hex_words(img))
        write_expect(ISS(img).run(), expf)
        out = subprocess.run(a.sim.split() + [f"+PROG={hexf}", f"+EXPECT={expf}"],
                             capture_output=True, text=True, timeout=1800).stdout
        res = re.search(r"RESULT (\w+)", out)
        st = dict((k, int(v)) for k, v in re.findall(r"(\w+)=(\d+)", (re.search(r"STATS (.*)", out) or [None, ""])[1]))
        ok = bool(res) and res.group(1) == "PASS"
        failed += not ok
        if not st:
            print(f"{name:16s} {res.group(1) if res else 'NO-OUTPUT':7s}"); print(out[-800:]); continue
        cpi = st["cycles"] / max(1, st["instret"])
        bacc = 1 - st["mispred"] / max(1, st["ctrl"])
        ih = 1 - st["ic_miss"] / max(1, st["ic_acc"])
        dh = 1 - st["dc_miss"] / max(1, st["dc_acc"]) if st["dc_acc"] else float("nan")
        print(f"{name:16s} {res.group(1) if res else '?':7s} {st['cycles']:8d} {st['instret']:8d} {cpi:5.2f} {bacc:7.1%} {ih:7.1%} {('   n/a' if dh != dh else format(dh, '7.1%'))}")
        if not ok:
            print("   " + "\n   ".join(l for l in out.splitlines() if "MISMATCH" in l or "FAIL" in l)[:600])
        rows.append(dict(test=name, ok=ok, cpi=round(cpi, 3), **st))
    if a.csv and rows:
        with open(a.csv, "w", newline="") as f:
            w = csv.DictWriter(f, fieldnames=rows[0].keys()); w.writeheader(); w.writerows(rows)
    print(f"\n{len(tests) - failed}/{len(tests)} passed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
