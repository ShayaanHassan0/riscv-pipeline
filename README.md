# 5-Stage Pipelined RV32I Processor with L1 Caches and gshare Branch Prediction

SystemVerilog implementation of a 5-stage in-order RISC-V (RV32I) core with split
I/D caches, a gshare + BTB branch predictor, a full hazard unit, and a
self-checking verification flow (assembler + golden-model ISS + RTL testbench).
Everything runs on free tools; no hardware needed.

```
        +--------------------------- cpu_subsystem ---------------------------+
        |   IF         ID          EX          MEM         WB                 |
        |  +----+   +--------+  +--------+  +--------+  +--------+            |
 PC --->|->| PC |-->| decode |->|  ALU   |->| D-cache|->| regfile|            |
        |  +----+   | regfile|  | branch |  | (WB/WA)|  |  write |            |
        |  I-cache  +--------+  | resolve|  +--------+  +--------+            |
        |  gshare+BTB     ^      +---+----+      ^                            |
        |     ^           |  hazard unit: forwarding, load-use stall           |
        |     +--- redirect (mispredict, 2-cycle penalty) ---+                 |
        +--------|--------------------------------------|-----------------------+
                 v  16 B line refills                    v  16 B line refills / write-backs
              +----------------- main_memory (8-cycle, shared, D-priority) ---+
```

## Microarchitecture

| Block | Design |
|---|---|
| Pipeline | IF / ID / EX / MEM / WB, in-order, branches resolve in EX |
| Hazards | Forwarding EX/MEM->EX and MEM/WB->EX, register-file write bypass (WB->ID), 1-cycle load-use stall |
| Branch prediction | gshare (8-bit GHR, 256 x 2-bit counters) + 64-entry direct-mapped BTB; predicted next-PC is carried down the pipe and compared in EX; mispredict penalty = 2 cycles. `BP_MODE=0` gives static not-taken for ablation |
| I-cache | direct-mapped, 16 B lines, 64 lines (1 KB) by default, FSM refill |
| D-cache | direct-mapped, write-back / write-allocate, byte strobes, 64 lines (1 KB), dirty-victim write-back |
| Main memory | behavioural, line-granular, `MEM_LATENCY` cycles (default 8), one shared array, arbiter gives the D-port priority |
| Stalls | I-miss stalls fetch only; D-miss freezes IF..MEM and bubbles WB |
| Halt | `ECALL`/`EBREAK`; younger instructions are flushed so nothing after it can write state |

CPI is reported as

$$\text{CPI}=\frac{\text{cycles}}{\text{instret}}$$

### A bug worth knowing about
When the D-cache stalls the pipeline, MEM/WB turns into a bubble. A value that EX
was *forwarding from MEM/WB* would be lost, so the stall re-latches the forwarded
operands into ID/EX (`idex_rs*_val <= fwd_rs*`). Without this, `t_cache` fails
(it is the only test that does; see `model/mutate.py`).

## Layout

```
rtl/     alu decoder regfile hazard_unit branch_predictor icache dcache
         main_memory riscv_core cpu_subsystem top
tb/      tb_top.sv            self-checking testbench
sw/      asm.py iss.py        assembler (no toolchain needed) + golden ISS
         selftest.py          validates assembler+ISS vs independent Python references
         run_tests.py         assemble -> ISS reference -> RTL sim -> report
         tests/*.s            5 directed tests + 5 benchmarks
model/   pipe_model.py        cycle-level Python transcription of the RTL
         mutate.py sweep.py   bug-injection check, design-space sweeps
```

## Running

```bash
make selftest            # no HDL tools: validate assembler + ISS
make model               # no HDL tools: cycle model vs ISS on all programs
make test                # Verilator >= 5: full RTL regression (PASS/FAIL + stats)
make bench               # benchmarks only, writes build/results.csv
make test MEM_LATENCY=20 DCACHE_LINES=32 BP_MODE=0   # design-space knobs
make test SIM=iverilog   # Icarus >= 12 (best effort)
make test WAVES=1        # then add +VCD to the sim command for waves
make lint                # verilator -Wall
make synth               # yosys resource estimate of cpu_subsystem
```

The testbench compares all 31 registers **and** the retired-instruction count with
the ISS, and prints a `STATS` line (cycles, mispredicts, cache misses, ...).

## Verification status (read this)

* **Verified in the environment this was generated in:** the assembler (known
  encodings), the ISS (10 programs, ~120 checks against independent Python
  implementations: `make selftest`), and the cycle-level model against the ISS on
  all 10 programs. Mutation tests confirm the suite catches missing load-use
  stalls, missing MEM/WB forwarding, and the stall-capture bug above.
* **Not yet run:** the SystemVerilog itself. No HDL simulator was available when
  this was written, so expect to fix a few tool-specific compile issues on the
  first `make test`. The RTL and `pipe_model.py` are line-by-line transcriptions,
  so a mismatch in the `STATS` line (cycle count) between them points straight at
  an RTL bug.
* Quote only numbers you measured from the RTL run, and only claim what you can
  explain in an interview.

## Cycle-model results (design-space exploration; confirm against RTL)

| Benchmark | CPI static-NT | CPI gshare+BTB | mispredicts (NT -> gshare) |
|---|---|---|---|
| bench_sort   | 1.52 | 1.23 | 3209 -> 733 |
| bench_fib    | 1.56 | 1.20 | 6096 -> 1739 |
| bench_matmul | 1.43 | 1.12 | 4221 -> 932 |
| bench_sieve  | 2.25 | 1.79 | 12140 -> 486 |
| bench_stream | 2.77 | 2.27 | 7100 -> 38 |

## Known limitations / possible extensions

* RV32I only (no M/A/C/CSRs); misaligned accesses unsupported; no self-modifying code (I-cache does not snoop the D-cache).
* JALR uses the BTB's last target (no return-address stack): recursive code mispredicts returns. A RAS is a natural next step (see `bench_fib`).
* Direct-mapped caches; try 2-way LRU, a store buffer, or next-line prefetch.
* Async-read cache arrays limit fmax; registering the cache read adds a fetch stage.
* Get fmax/area with Yosys + nextpnr or Vivado; run `riscv-tests` / a C benchmark (CoreMark) once you have a RISC-V gcc.

## Resume bullets (fill in X/Y from your RTL run)

* Designed and verified a 5-stage pipelined RV32I processor in SystemVerilog with data forwarding, load-use stalling, and branch flushing; verified against a Python golden-model ISS (register file + retired-instruction count) across 10 directed and benchmark programs.
* Implemented split direct-mapped L1 I/D caches (write-back/write-allocate D-cache) over a latency-modelled shared memory, with FSM-based refill and dirty-victim write-back.
* Added a gshare + BTB branch predictor, cutting mispredictions from X to Y and CPI from X to Y on sort/Fibonacci/matrix-multiply benchmarks.
