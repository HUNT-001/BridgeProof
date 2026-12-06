# BridgeProof - top-level commands (Milestone 1 subset)
SHELL      := /bin/bash
VERILATOR  ?= verilator
SEED       ?= 1
TEST       ?= all
NTXN       ?= 400
BUILD      := build

RTL   := rtl/bridge_pkg.sv rtl/apb_decoder.sv rtl/axi_apb_bridge.sv
TB    := dv/assertions/bridge_sva.sv dv/tb/apb_target_model.sv dv/tb/tb_top.sv
WAIVE := lint/waivers.vlt
SIM   := $(BUILD)/obj_dir/Vtb_top

.PHONY: help lint rtl-smoke regress-seeds waves clean

help:
	@echo "make lint                 Verilator -Wall lint of the RTL"
	@echo "make rtl-smoke [SEED=n]   build + run the self-checking smoke TB"
	@echo "make rtl-smoke TEST=<id>  run one test (see dv/tb/tb_top.sv run list)"
	@echo "make regress-seeds        rtl-smoke over a fixed seed list"
	@echo "make waves TEST=<id>      run with VCD dump -> $(BUILD)/waves.vcd"
	@echo "make clean"

lint:
	$(VERILATOR) --lint-only -Wall $(WAIVE) $(RTL) --top-module axi_apb_bridge

$(SIM): $(RTL) $(TB) $(WAIVE)
	$(VERILATOR) --binary --timing --assert --timescale 1ns/1ps -Wno-fatal -Wno-lint -Wno-style \
	  -Mdir $(BUILD)/obj_dir -j 0 --top-module tb_top $(WAIVE) $(RTL) $(TB) \
	  -o Vtb_top > $(BUILD)/build.log 2>&1 || (cat $(BUILD)/build.log; exit 1)

$(BUILD):
	@mkdir -p $(BUILD)

rtl-smoke: | $(BUILD)
	@$(MAKE) --no-print-directory $(SIM)
	cd $(BUILD) && ./obj_dir/Vtb_top +seed=$(SEED) +test=$(TEST) +ntxn=$(NTXN) | tee smoke_seed$(SEED).log

SEEDS ?= 1 2 3 4 5 6 7 8 9 10
regress-seeds: | $(BUILD)
	@$(MAKE) --no-print-directory $(SIM)
	@fail=0; for s in $(SEEDS); do \
	  if ./$(SIM) +seed=$$s +ntxn=$(NTXN) > $(BUILD)/smoke_seed$$s.log 2>&1; \
	  then echo "seed $$s PASS"; else echo "seed $$s FAIL"; fail=1; fi; done; exit $$fail

waves: | $(BUILD)
	@$(MAKE) --no-print-directory $(SIM)
	cd $(BUILD) && ./obj_dir/Vtb_top +seed=$(SEED) +test=$(TEST) +vcd

clean:
	rm -rf $(BUILD)
