# Copyright (C) 2013-2019 Christophe Clienti - All Rights Reserved

# make <target> SIBLING=64b works on axi_stream_tcp_socket_64b instead, the
# same function on 64-bit streams: lint, synthesis and its own bench.
SIBLING           ?=

TOP_MODULE        ?= axi_stream_tcp_socket$(if $(SIBLING),_$(SIBLING))
TOP_FILE          ?= ../src/$(TOP_MODULE).sv
TOP_DEPS          ?= ../../tcp_connection_fsm \
			../../tcp_rx_parser \
			../../tcp_tx_frame \
			../../tcp_rx_parser/src/tcp_rx_parser_64b.sv \
			../../tcp_tx_frame/src/tcp_tx_frame_64b.sv \
			../../tcp_tx_ring_64b \
			../../../../lib/axi_stream_packet_fifo \
			../../../../lib/axi_stream_head_pad \
			../../../../lib/axi_stream_head_trim

TESTBENCH_MODULE  ?= $(TOP_MODULE)_tb
TESTBENCH_FILE    ?= ../src/$(TESTBENCH_MODULE).sv
TESTBENCH_DEPS    ?= ../src/axi_stream_tcp_socket_64b.sv \
			../../tcp_model

VIVADO_BOARDFILE  ?= $(TOP_MODULE).xdc
VIVADO_PROJECT_OOC ?= 1

include ../../../../Makefiles/common.mk
include ../../../../Makefiles/wavedisp.mk
include ../../../../Makefiles/iverilog.mk
include ../../../../Makefiles/verilator.mk
include ../../../../Makefiles/vivado.mk

# check.iverilog and check.verilator also run the bench of the 64-bit
# sibling, unless a sibling or TESTBENCH_MODULE was given on the command
# line.
OTHER_TESTBENCHES = axi_stream_tcp_socket_64b_tb

ifeq ($(origin TESTBENCH_MODULE)$(SIBLING),file)
check.iverilog: $(addprefix check.iverilog@,$(OTHER_TESTBENCHES))
check.verilator: $(addprefix check.verilator@,$(OTHER_TESTBENCHES))
endif

check.iverilog@%:
	@$(MAKE) --no-print-directory check.iverilog TESTBENCH_MODULE=$*

check.verilator@%:
	@$(MAKE) --no-print-directory check.verilator TESTBENCH_MODULE=$*
