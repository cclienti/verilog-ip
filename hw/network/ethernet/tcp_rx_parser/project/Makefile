# Copyright (C) 2013-2019 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= tcp_rx_parser
TOP_FILE          ?= ../src/tcp_rx_parser.sv
TOP_DEPS          ?=

TESTBENCH_MODULE  ?= tcp_rx_parser_tb
TESTBENCH_FILE    ?= ../src/$(TESTBENCH_MODULE).sv
TESTBENCH_DEPS    ?= ../../tcp_model $(VERILOWER_OUTPUTS)

# The same parser written behaviourally and lowered by verilower, in two
# variants: its flags decoded from the state (lw_dec) and registered
# (lw_reg). The hand-written tcp_rx_parser stays the design;
# tcp_rx_parser_lw_tb runs both variants in lockstep against it.
VERILOWER_OUTPUTS  = ../src/tcp_rx_parser_lw_dec.sv ../src/tcp_rx_parser_lw_reg.sv

VIVADO_BOARDFILE  ?= tcp_rx_parser.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../../Makefiles/common.mk
include ../../../../Makefiles/wavedisp.mk
include ../../../../Makefiles/iverilog.mk
include ../../../../Makefiles/verilator.mk
include ../../../../Makefiles/vivado.mk
include ../../../../Makefiles/veriparse.mk

# check.iverilog and check.verilator also run the lockstep bench, unless
# TESTBENCH_MODULE was given on the command line.
OTHER_TESTBENCHES = tcp_rx_parser_lw_tb

ifeq ($(origin TESTBENCH_MODULE),file)
check.iverilog: $(addprefix check.iverilog@,$(OTHER_TESTBENCHES))
check.verilator: $(addprefix check.verilator@,$(OTHER_TESTBENCHES))
endif

check.iverilog@%:
	@$(MAKE) --no-print-directory check.iverilog TESTBENCH_MODULE=$*

check.verilator@%:
	@$(MAKE) --no-print-directory check.verilator TESTBENCH_MODULE=$*
