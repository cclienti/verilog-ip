# Component Library
# Copyright (C) 2026 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= cordic
TOP_FILE          ?= ../src/cordic.sv
TOP_DEPS          ?=

TESTBENCH_MODULE  ?= cordic_tb
TESTBENCH_FILE    ?= ../src/$(TESTBENCH_MODULE).sv
TESTBENCH_DEPS    ?= $(VERILOWER_OUTPUTS)

# The same CORDIC written behaviourally and lowered by verilower, in two
# variants: its cycle loop kept as a loop (lw_roll) and unrolled, a state
# per cycle (lw_unr). Each is lowered at STEPS = 1, 2 and 4, the iterations
# run per cycle, as <variant>_k<steps>. The hand-written cordic stays the
# design; cordic_tb runs every lowered module in lockstep against it at the
# same STEPS.
VERILOWER_STEPS   = 1 2 4
VERILOWER_OUTPUTS = $(foreach V,roll unr,$(foreach K,$(VERILOWER_STEPS),../src/cordic_lw_$(V)_k$(K).sv))
$(foreach V,roll unr,$(foreach K,$(VERILOWER_STEPS), \
  $(eval VERILOWER_SOURCE.cordic_lw_$(V)_k$(K) = ../src/cordic_lw_$(V).beh.sv) \
  $(eval VERILOWER_FLAGS.cordic_lw_$(V)_k$(K) = -p '{STEPS: $(K)}')))

VIVADO_BOARDFILE  ?= cordic.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../Makefiles/common.mk
include ../../../Makefiles/iverilog.mk
include ../../../Makefiles/verilator.mk
include ../../../Makefiles/vivado.mk
include ../../../Makefiles/veriparse.mk
