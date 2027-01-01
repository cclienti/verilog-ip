# Copyright (C) 2013-2019 Christophe Clienti - All Rights Reserved

TOP_MODULE        ?= crc32_lanes
TOP_FILE          ?= ../src/crc32_lanes.sv
TOP_DEPS          ?= ../../crc32

TESTBENCH_MODULE  ?= crc32_lanes_tb
TESTBENCH_FILE    ?= ../src/crc32_lanes_tb.sv
TESTBENCH_DEPS    ?=

VIVADO_BOARDFILE  ?= crc32_lanes.xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../Makefiles/common.mk
include ../../../Makefiles/wavedisp.mk
include ../../../Makefiles/iverilog.mk
include ../../../Makefiles/verilator.mk
include ../../../Makefiles/vivado.mk
