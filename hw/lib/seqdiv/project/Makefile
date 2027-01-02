# Component Library
# Copyright (C) 2026 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= seqdiv
TOP_FILE          ?= ../src/seqdiv.sv
TOP_DEPS          ?=

TESTBENCH_MODULE  ?= seqdiv_tb
TESTBENCH_FILE    ?= ../src/$(TESTBENCH_MODULE).sv
TESTBENCH_DEPS    ?= ../src/seqdiv_pipe.sv ../src/seqdiv_pipe_srt.sv ../src/seqdiv_pipe_par.sv

# seqdiv_pipe is the same division with a stage per cycle of seqdiv, a
# division taken at every cycle. seqdiv_pipe_srt is the same again by SRT
# division, its remainder kept in carry-save form, for a high clock rate;
# seqdiv_pipe_par subtracts every multiple of the divisor side by side, for
# a short latency. seqdiv_tb checks the three in each lane; for the other
# targets each is a top of its own, with the constraints of seqdiv_pipe,
# whose ports they share:
#   make lint.verilator TOP_MODULE=seqdiv_pipe
#   make impl.vivado    TOP_MODULE=seqdiv_pipe_srt
ifneq ($(filter seqdiv_pipe seqdiv_pipe_srt seqdiv_pipe_par,$(TOP_MODULE)),)
TOP_FILE           = ../src/$(TOP_MODULE).sv
VIVADO_BOARDFILE  ?= seqdiv_pipe.xdc
endif

VIVADO_BOARDFILE  ?= seqdiv.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../Makefiles/common.mk
include ../../../Makefiles/iverilog.mk
include ../../../Makefiles/verilator.mk
include ../../../Makefiles/vivado.mk
include ../../../Makefiles/veriparse.mk
