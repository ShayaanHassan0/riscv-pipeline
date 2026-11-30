# RISC-V 5-stage pipeline: build & test.
#   make test                       run all tests on Verilator
#   make test SIM=iverilog          ... on Icarus Verilog (>= 12, best effort)
#   make test MEM_LATENCY=20 DCACHE_LINES=32 BP_MODE=0   (design-space knobs)
#   make test TRACE=1               build with per-branch trace (see model/trace_diff.py)
#   make selftest                   validate assembler + ISS (no HDL tools needed)
#   make model                      cycle-level Python model vs ISS (no HDL tools needed)
SIM          ?= verilator
BUILD        ?= build
MEM_LATENCY  ?= 8
ICACHE_LINES ?= 64
DCACHE_LINES ?= 64
BP_MODE      ?= 1
BTB_BITS     ?= 6
GHR_BITS     ?= 8

RTL := rtl/alu.sv rtl/decoder.sv rtl/regfile.sv rtl/hazard_unit.sv \
       rtl/branch_predictor.sv rtl/icache.sv rtl/dcache.sv rtl/main_memory.sv \
       rtl/riscv_core.sv rtl/cpu_subsystem.sv rtl/top.sv
TB  := tb/tb_top.sv

PARAMS := MEM_LATENCY=$(MEM_LATENCY) ICACHE_LINES=$(ICACHE_LINES) DCACHE_LINES=$(DCACHE_LINES) \
          BP_MODE=$(BP_MODE) BTB_BITS=$(BTB_BITS) GHR_BITS=$(GHR_BITS)

ifeq ($(SIM),verilator)
SIMCMD := $(BUILD)/obj/sim
$(SIMCMD): $(RTL) $(TB) rtl/defs.svh
	mkdir -p $(BUILD)/obj
	verilator --binary --timing -Wno-fatal -Wno-TIMESCALEMOD -Wno-WIDTH -Wno-UNOPTFLAT -Irtl --top-module tb_top \
	  $(foreach p,$(PARAMS),-G$(word 1,$(subst =, ,$(p)))=$(word 2,$(subst =, ,$(p)))) \
	  $(if $(WAVES),--trace -DWAVES,) $(if $(TRACE),-DTRACE,) --Mdir $(BUILD)/obj -o sim $(RTL) $(TB)
else
SIMCMD := vvp $(BUILD)/sim.vvp
$(BUILD)/sim.vvp: $(RTL) $(TB) rtl/defs.svh
	mkdir -p $(BUILD)
	iverilog -g2012 -Irtl -s tb_top \
	  $(foreach p,$(PARAMS),-P tb_top.$(p)) $(if $(WAVES),-DWAVES,) $(if $(TRACE),-DTRACE,) -o $@ $(RTL) $(TB)
SIMCMD_DEP := $(BUILD)/sim.vvp
endif

.PHONY: build test bench selftest model lint clean synth
build: $(or $(SIMCMD_DEP),$(SIMCMD))

test: build selftest
	python3 sw/run_tests.py --sim "$(SIMCMD)" --build-dir $(BUILD)

bench: build
	python3 sw/run_tests.py --sim "$(SIMCMD)" --build-dir $(BUILD) --only bench --csv $(BUILD)/results.csv

selftest:
	python3 sw/selftest.py | tail -1

model:
	python3 model/pipe_model.py

lint:
	verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSED -Irtl --top-module top $(RTL)

synth:
	yosys -q -p "read_verilog -sv -Irtl $(RTL); synth -top cpu_subsystem -flatten; stat"

clean:
	rm -rf $(BUILD)
