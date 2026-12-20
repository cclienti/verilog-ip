# Copyright (C) 2013-2019 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= uart_reg_if
TOP_FILE          ?= ../src/uart_reg_if.sv

TESTBENCH_MODULE  ?= uart_reg_if_tb
TESTBENCH_FILE    ?= ../src/$(TESTBENCH_MODULE).sv
TESTBENCH_DEPS    ?= $(VERILOWER_OUTPUTS)

# The same interface written behaviourally and lowered by verilower, in
# two variants: the control alone, the datapath unchanged (lw), and the
# bytes of a register unrolled, a state per byte and no byte counter
# (lw_unr). The hand-written uart_reg_if stays the design;
# uart_reg_if_lw_tb runs both variants in lockstep against it.
VERILOWER_OUTPUTS  = ../src/uart_reg_if_lw.sv ../src/uart_reg_if_lw_unr.sv

VIVADO_BOARDFILE   ?= uart_reg_if.xdc
VIVADO_PROJECT_OOC ?= 1


include ../../../Makefiles/common.mk
include ../../../Makefiles/wavedisp.mk
include ../../../Makefiles/iverilog.mk
include ../../../Makefiles/verilator.mk
include ../../../Makefiles/vivado.mk
include ../../../Makefiles/veriparse.mk

# check.iverilog and check.verilator also run the lockstep bench, unless
# TESTBENCH_MODULE was given on the command line.
OTHER_TESTBENCHES = uart_reg_if_lw_tb

ifeq ($(origin TESTBENCH_MODULE),file)
check.iverilog: $(addprefix check.iverilog@,$(OTHER_TESTBENCHES))
check.verilator: $(addprefix check.verilator@,$(OTHER_TESTBENCHES))
endif

check.iverilog@%:
	@$(MAKE) --no-print-directory check.iverilog TESTBENCH_MODULE=$*

check.verilator@%:
	@$(MAKE) --no-print-directory check.verilator TESTBENCH_MODULE=$*
