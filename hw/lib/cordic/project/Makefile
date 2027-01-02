# Component Library
# Copyright (C) 2026 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= cordic
TOP_FILE          ?= ../src/cordic.sv
TOP_DEPS          ?=

TESTBENCH_MODULE  ?= cordic_tb
TESTBENCH_FILE    ?= ../src/$(TESTBENCH_MODULE).sv
TESTBENCH_DEPS    ?= ../src/cordic_pipe.sv

# cordic_pipe is the same CORDIC spread over a free number of stages, an
# operation taken at every cycle. cordic_tb checks it in each lane; for
# the other targets it is a top of its own:
#   make lint.verilator TOP_MODULE=cordic_pipe
#   make impl.vivado    TOP_MODULE=cordic_pipe
ifeq ($(TOP_MODULE),cordic_pipe)
TOP_FILE           = ../src/cordic_pipe.sv
VIVADO_BOARDFILE  ?= cordic_pipe.xdc
endif

VIVADO_BOARDFILE  ?= cordic.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../Makefiles/common.mk
include ../../../Makefiles/iverilog.mk
include ../../../Makefiles/verilator.mk
include ../../../Makefiles/vivado.mk
include ../../../Makefiles/veriparse.mk
