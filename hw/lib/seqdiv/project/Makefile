# Component Library
# Copyright (C) 2026 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= seqdiv
TOP_FILE          ?= ../src/seqdiv.sv
TOP_DEPS          ?=

TESTBENCH_MODULE  ?= seqdiv_tb
TESTBENCH_FILE    ?= ../src/$(TESTBENCH_MODULE).sv
TESTBENCH_DEPS    ?= $(VERILOWER_OUTPUTS)

# The same divider written behaviourally and lowered by verilower, in two
# variants: its cycle loop kept as a loop (lw_roll) and unrolled, a state
# per cycle (lw_unr). Each is lowered at RADIX_BITS = 1, 2, 4 and 8, the
# quotient bits computed per cycle, as <variant>_k<bits>. The hand-written
# seqdiv stays the design; seqdiv_tb runs every lowered module in lockstep
# against it at the same RADIX_BITS.
VERILOWER_RADIX_BITS = 1 2 4 8
VERILOWER_OUTPUTS    = $(foreach V,roll unr,$(foreach K,$(VERILOWER_RADIX_BITS),../src/seqdiv_lw_$(V)_k$(K).sv))
$(foreach V,roll unr,$(foreach K,$(VERILOWER_RADIX_BITS), \
  $(eval VERILOWER_SOURCE.seqdiv_lw_$(V)_k$(K) = ../src/seqdiv_lw_$(V).beh.sv) \
  $(eval VERILOWER_FLAGS.seqdiv_lw_$(V)_k$(K) = -p '{RADIX_BITS: $(K)}')))

VIVADO_BOARDFILE  ?= seqdiv.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../Makefiles/common.mk
include ../../../Makefiles/iverilog.mk
include ../../../Makefiles/verilator.mk
include ../../../Makefiles/vivado.mk
include ../../../Makefiles/veriparse.mk
