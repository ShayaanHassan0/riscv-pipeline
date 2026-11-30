import glob, os, sys
from pipe_model import run_program
tests = sorted(glob.glob(os.path.join(os.path.dirname(__file__), "..", "sw", "tests", "*.s")))
for bug in ("no_load_use", "no_wb_fwd", "no_capture"):
    caught = []
    for p in tests:
        _, _, errs = run_program(p, bug={bug})
        if errs: caught.append(os.path.basename(p))
    print(f"{bug:12s} caught by {len(caught)}/{len(tests)}: {', '.join(caught) or 'NONE  <-- test gap'}")
