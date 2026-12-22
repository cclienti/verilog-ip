# Generic Xilinx Compilation with a Non-Project Flow
# Copyright (C) 2013-2014 Christophe Clienti - All Rights Reserved

# Where the tool lives. Empty by default, so the bare name goes through
# PATH. Vivado is usually not on PATH, so either put it there --
#
#   export PATH="$HOME/Xilinx/2025.1/Vivado/bin:$PATH"
#
# -- or set VIVADO_BIN_DIR, on the command line or exported from a shell
# rc, which make imports as a variable of the same name.
#
# abspath, not a plain join: three of the recipes below cd into their
# output directory first, so a relative prefix would no longer resolve.
# It also absorbs a trailing slash.
VIVADO_BIN_DIR     ?=
VIVADO_PREFIX       = $(if $(VIVADO_BIN_DIR),$(abspath $(VIVADO_BIN_DIR))/)
VIVADO             ?= $(VIVADO_PREFIX)vivado

# The resolved executable, used only to find glbl.v inside the install.
# `which` hands back an absolute path unchanged, so this works whether the
# name came from PATH or from VIVADO_BIN_DIR.
VIVADO_EXE         := $(shell which $(VIVADO) 2>/dev/null)
VIVADO_INSTALL_DIR := $(realpath $(dir $(VIVADO_EXE))/..)
GLBL_SRC           := $(VIVADO_INSTALL_DIR)/data/verilog/src/glbl.v

VIVADO_TOP_MODULE      ?= $(TOP_MODULE)
VIVADO_PROJECT_NAME    ?= $(VIVADO_TOP_MODULE)
VIVADO_PART            ?= "xc7z020clg484-1"
VIVADO_SYNTH_OPTIONS   ?= -flatten_hierarchy full -mode out_of_context

# Anchored to this makefile's own location rather than a depth-relative
# path: projects include vivado.mk from three levels down (hw/lib) or
# four (hw/network/<family>), and a ../../../ default silently resolved
# to a nonexistent file for the deeper ones, running them unconstrained.
# Pure make, so it also works outside a git checkout.
VIVADO_MK_DIR          := $(dir $(lastword $(MAKEFILE_LIST)))
VIVADO_BOARDFILE       ?= $(abspath $(VIVADO_MK_DIR)../boards/zedboard/zedboard.xdc)

# Set to 1 for module-level (out-of-context) projects: synth_1 runs with
# -mode out_of_context, so no IOBUFs are inserted and implementation does
# not require pin placement. The project-mode equivalent of the default
# VIVADO_SYNTH_OPTIONS, which only applies to the non-project
# vivado-gen-* targets.
VIVADO_PROJECT_OOC     ?= 0

# Set to 1 on board-level projects: impl.vivado also writes
# $(TOP_MODULE).bit into vivado-post-impl/. Needs full pin constraints,
# meaningless together with VIVADO_PROJECT_OOC.
VIVADO_BITSTREAM       ?= 0

# JTAG device programmed by program.vivado: a hw_device name or glob
# (e.g. xc7z020_1), declared by each board project. No automatic
# guess: a chain can hold a DAP and several identical parts, and the
# hw_device PART property is the bare device name, so any inference is
# one surprise away from programming the wrong chip.
VIVADO_JTAG_DEVICE     ?=

.PHONY: vivado-project.tcl vivado-gen-post-syn.tcl vivado-gen-post-impl.tcl vivado-program.tcl
.PHONY: project.vivado synth.vivado impl.vivado floorplan.vivado program.vivado
.PHONY: clean.vivado distclean.vivado

HELP_ENTRIES += 'project.vivado|generate the vivado project'
HELP_ENTRIES += 'synth.vivado|synthesize the design (VIVADO_PART=$(VIVADO_PART))'
HELP_ENTRIES += 'impl.vivado|place & route the design (VIVADO_PART=$(VIVADO_PART))'

project.vivado: vivado-project.tcl
	mkdir -p vivado-project
	cd vivado-project && $(VIVADO) -mode batch -source ../$^ -tclargs $(VIVADO_PROJECT_NAME) $(VIVADO_TOP_MODULE) $(VIVADO_PART)

vivado-project.tcl: $(ALL_TOP_FILES)
	@echo "Generating $@"
	@echo "### Vivado $(TOP_MODULE) script to create project" > $@
	@echo "create_project $(TOP_MODULE) . -part $(VIVADO_PART) -force" >> $@
	@echo "add_files {" >> $@
	@for f in $(ALL_TOP_FILES); do echo "  $$f" >> $@; done
	@echo "}" >> $@
	@echo "set_property top $(TOP_MODULE) [current_fileset]" >> $@
	@if [ -n "$(VIVADO_BOARDFILE)" ] && [ -f "$(VIVADO_BOARDFILE)" ]; then \
		echo "add_files -fileset constrs_1 $(abspath $(VIVADO_BOARDFILE))" >> $@; \
	else \
		echo 'puts "WARNING: boardfile $(VIVADO_BOARDFILE) not found: project has NO constraints"' >> $@; \
	fi
	@if [ "$(VIVADO_PROJECT_OOC)" = "1" ]; then \
		echo "set_property -name {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} -value {-mode out_of_context} -objects [get_runs synth_1]" >> $@; \
	fi
	@echo "close_project -quiet" >> $@

synth.vivado: vivado-gen-post-syn.tcl
	mkdir -p vivado-post-syn
	cd vivado-post-syn && $(VIVADO) -mode batch -source ../$^ -notrace -nolog -nojournal
	cp -f $(GLBL_SRC) vivado-post-syn/glbl.v

vivado-gen-post-syn.tcl: $(ALL_TOP_FILES)
	@echo "Generating $@"
	@echo "### Vivado $(TOP_MODULE) script for post synthesis simulation" > $@
	@echo "read_verilog {" >> $@
	@for f in $(ALL_TOP_FILES); do echo "  $$f" >> $@; done
	@echo "}" >> $@
	@if [ -n "$(VIVADO_BOARDFILE)" ] && [ -f "$(VIVADO_BOARDFILE)" ]; then \
		echo "read_xdc $(abspath $(VIVADO_BOARDFILE))" >> $@; \
	else \
		echo 'puts "WARNING: boardfile $(VIVADO_BOARDFILE) not found: running UNCONSTRAINED, timing numbers are meaningless"' >> $@; \
	fi
	@echo "synth_design -top $(TOP_MODULE) -part $(VIVADO_PART) $(VIVADO_SYNTH_OPTIONS) -include_dirs \"$(INCLUDE_DIRS)\"" >> $@
	@echo "write_verilog -force -include_xilinx_libs -mode funcsim $(TOP_MODULE)_syn.v" >> $@
	@echo "report_utilization -file post_synth_util.rpt" >> $@
	@echo "report_timing_summary -file post_synth_timing.rpt" >> $@
	@echo "exit" >> $@

# phys_opt_design runs after placement, its documented default
# position, not after routing. The post-route mode segfaulted in
# Vivado 2026.1 on 4 of 17 out-of-context runs of the ethernet
# components (HAPSPathLenReduct::optimizeSingleNet into
# HAPSRouteMgr::route, per the hs_err log), every time while working
# a net that drives an unbuffered output port with negative slack.
# axi_stream_icmp_echo, which crashed twice post-route, went through
# the post-place mode and routed to the WNS the crashed run had
# estimated; the other three were reproduced with no phys_opt at all.
# Post-place phys_opt sees estimated routing, which is what the
# critical-path optimizations are designed for; the post-route mode
# is the tool's own opt-in extra for designs within 0.5 ns of closing,
# and it said so on each crashed run.
impl.vivado: vivado-gen-post-impl.tcl
	mkdir -p vivado-post-impl
	cd vivado-post-impl && $(VIVADO) -mode batch -source ../$^ -notrace -nolog -nojournal
	cp -f $(GLBL_SRC) vivado-post-impl/glbl.v

vivado-gen-post-impl.tcl: $(ALL_TOP_FILES)
	@echo "Generating $@"
	@echo "### Vivado $(TOP_MODULE) script for post implementation simulation" > $@
	@echo "read_verilog {" >> $@
	@for f in $(ALL_TOP_FILES); do echo "  $$f" >> $@; done
	@echo "}" >> $@
	@if [ -n "$(VIVADO_BOARDFILE)" ] && [ -f "$(VIVADO_BOARDFILE)" ]; then \
		echo "read_xdc $(abspath $(VIVADO_BOARDFILE))" >> $@; \
	else \
		echo 'puts "WARNING: boardfile $(VIVADO_BOARDFILE) not found: running UNCONSTRAINED, timing numbers are meaningless"' >> $@; \
	fi
	@echo "synth_design -top $(TOP_MODULE) -part $(VIVADO_PART) $(VIVADO_SYNTH_OPTIONS) -include_dirs \"$(INCLUDE_DIRS)\"" >> $@
	@echo "opt_design" >> $@
	@echo "place_design" >> $@
	@echo "phys_opt_design" >> $@
	@echo "route_design" >> $@
	@echo "write_checkpoint -force $(TOP_MODULE)_impl.dcp" >> $@
	@echo "write_verilog -force -include_xilinx_libs -mode timesim -sdf_anno true $(TOP_MODULE)_impl.v" >> $@
	@echo "report_utilization -file post_impl_util.rpt" >> $@
	@echo "report_timing_summary -file post_impl_timing.rpt" >> $@
	@if [ "$(VIVADO_BITSTREAM)" = "1" ]; then \
		echo "write_bitstream -force $(TOP_MODULE).bit" >> $@; \
	fi
	@echo "exit" >> $@

floorplan.vivado:
	$(VIVADO) vivado-post-impl/$(TOP_MODULE)_impl.dcp

HELP_ENTRIES += 'floorplan.vivado|open the post-implementation floorplan in the gui'

# JTAG programming of the impl.vivado bitstream, into the device the
# project names in VIVADO_JTAG_DEVICE.
#
# The generated script retries open_hw_target while the cable settles.
# A Platform Cable USB II downloads its firmware the first time it is
# used after a cold plug and re-enumerates on the USB bus while
# connect_hw_server is already running. Measured twice, two failure
# shapes: the target is simply not there yet (b2fb2ee, the cable came
# back a second later and the identical rerun worked), or a hw_server
# born inside that window lists phantom targets that never open --
# three of them, named jsn1..jsn3, on a server started between the
# cable's two enumerations -- and since hw_server outlives the Vivado
# session every rerun met the same stale list. Waiting only while the
# list was empty covered the first shape and not the second. Both fail
# open_hw_target with the same "no active target available", so that
# one error is retried after a refresh_hw_server, up to 15 s; any other
# error goes through at once. A target that opens onto an empty chain
# means the board is off or the ribbon is loose, open_hw_target says so
# itself, and retrying that would only bury the message under a delay.
# The give-up is a return -code error, not error: a plain error inside
# the loop drags the loop body into the Tcl traceback under the message.
program.vivado: vivado-program.tcl
	@test -f vivado-post-impl/$(TOP_MODULE).bit || \
		{ echo "ERROR: vivado-post-impl/$(TOP_MODULE).bit not found, run impl.vivado (VIVADO_BITSTREAM=1) first"; exit 1; }
	cd vivado-post-impl && $(VIVADO) -mode batch -source ../vivado-program.tcl -notrace -nolog -nojournal

vivado-program.tcl:
	@test -n "$(VIVADO_JTAG_DEVICE)" || \
		{ echo "ERROR: VIVADO_JTAG_DEVICE is not set; declare the hw_device to program (e.g. xc7z020_1) in the project Makefile"; exit 1; }
	@echo "Generating $@"
	@echo "### Vivado $(TOP_MODULE) script to program the bitstream over JTAG" > $@
	@echo "open_hw_manager" >> $@
	@echo "# Is a hw_server already listening? If not, the one connect_hw_server" >> $@
	@echo "# launches is ours, and ours to restart below; a server somebody" >> $@
	@echo "# else started is never touched" >> $@
	@echo "set ours [catch {close [socket localhost 3121]}]" >> $@
	@echo "# A cable that downloads its firmware on first use re-enumerates" >> $@
	@echo "# while we are already connecting: the target is then missing, or" >> $@
	@echo "# listed stale by a server that saw both incarnations. The same" >> $@
	@echo "# happens when this script had to launch hw_server itself: it" >> $@
	@echo "# returns from connect_hw_server before the new server has" >> $@
	@echo "# enumerated the cable. Both open_hw_target AND refresh_hw_server" >> $@
	@echo "# fail the same way then (44-494), so both sit inside the catch:" >> $@
	@echo "# an earlier version caught only the open, and the refresh on the" >> $@
	@echo "# retry path killed the script three seconds in -- the first" >> $@
	@echo "# run after a cold start always failed, the second, finding the" >> $@
	@echo "# server the first had left behind already settled, always worked" >> $@
	@echo "# What the kernel log showed, on a Platform Cable USB II whose udev" >> $@
	@echo "# rule only sets permissions: the cable idles firmware-less (03fd:0007," >> $@
	@echo "# LED red); only a hw_server at its STARTUP loads the firmware, which" >> $@
	@echo "# takes about nine seconds and two re-enumerations, so open_hw_target" >> $@
	@echo "# right after connect_hw_server lands before the target is registered" >> $@
	@echo "# -- every first run failed. About a minute after its last client the" >> $@
	@echo "# launched server exits and the cable falls back to 0007, hence every" >> $@
	@echo "# time. And a server never loads firmware into a cable that turns up" >> $@
	@echo "# firmware-less after it started: retrying that server is hopeless," >> $@
	@echo "# restarting it is the cure. So: retry, and restart the server if" >> $@
	@echo "# this script launched it, found by the PID listening on 3121, never" >> $@
	@echo "# by name -- on the second failure, then every tenth. The second," >> $@
	@echo "# because the run on the board showed the pattern exactly: failure 1" >> $@
	@echo "# is connect_hw_server's 44-494, and every refresh after it returned" >> $@
	@echo "# 44-469, no current hw_target, nine times out of nine; one refresh" >> $@
	@echo "# is given its chance and the other eight seconds are not spent." >> $@
	@echo "#" >> $@
	@echo "# The error (44-494, no active target) is thrown by connect_hw_server" >> $@
	@echo "# itself, which selects a target as it connects -- not by" >> $@
	@echo "# open_hw_target. Three versions of this loop wrapped only the open" >> $@
	@echo "# and never ran once: the script died at the connect above them, and" >> $@
	@echo "# -notrace hid which command had failed. The whole acquisition is" >> $@
	@echo "# inside the catch now, and the retry does not look at the message" >> $@
	@echo "set tries 0" >> $@
	@echo "while {[catch {" >> $@
	@echo "    if {[llength [get_hw_servers -quiet]] == 0} { connect_hw_server } else { refresh_hw_server -quiet }" >> $@
	@echo "    open_hw_target" >> $@
	@echo "  } err]} {" >> $@
	@echo "  if {[incr tries] > 40} {" >> $@
	@echo "    puts \"program.vivado: giving up after \$$tries tries. Cable LED red means no firmware: 'pgrep -a hw_server', stop the stale one by PID, run again\"" >> $@
	@echo "    return -code error \$$err" >> $@
	@echo "  }" >> $@
	@echo "  puts \"program.vivado: JTAG target not acquired, retry \$$tries/40, caught: [lindex [split \$$err \\n] 0]\"" >> $@
	@echo "  if {\$$ours && (\$$tries == 2 || \$$tries % 10 == 0)} {" >> $@
	@echo "    if {[catch {exec sh -c {ss -H -ltnp 'sport = :3121' | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2}} pid] || ![string is integer -strict \$$pid]} { set pid {} }" >> $@
	@echo "    puts \"program.vivado: restarting the hw_server this script launched (pid '\$$pid') so it reloads the cable firmware\"" >> $@
	@echo "    catch {disconnect_hw_server}" >> $@
	@echo "    if {\$$pid ne {}} { catch {exec kill \$$pid} }" >> $@
	@echo "    after 3000" >> $@
	@echo "  } else {" >> $@
	@echo "    after 1000" >> $@
	@echo "  }" >> $@
	@echo "}" >> $@
	@echo "set dev [lindex [get_hw_devices -quiet {$(VIVADO_JTAG_DEVICE)}] 0]" >> $@
	@echo "if {\$$dev eq {}} { error \"no device matching $(VIVADO_JTAG_DEVICE) in the JTAG chain: [get_hw_devices]\" }" >> $@
	@echo "current_hw_device \$$dev" >> $@
	@echo "set_property PROGRAM.FILE $(TOP_MODULE).bit \$$dev" >> $@
	@echo "program_hw_devices \$$dev" >> $@
	@echo "close_hw_manager" >> $@

HELP_ENTRIES += 'program.vivado|program the impl.vivado bitstream over JTAG'

clean:: clean.vivado
distclean:: distclean.vivado

# Only what comes back in seconds: the scratch directory, the journals
# and logs, the jvm crash dumps, and the tcl scripts this file generates.
#
# The journals and logs are named rather than globbed: vivado.* also
# matched vivado.xdc, a constraint file kept in the repository, and
# clean deleted it. The same care applies to the directories -- the old
# `rm -rf vivado-*` here swept up vivado-post-syn along with them.
clean.vivado:
	rm -rf .Xil
	rm -f vivado.jou vivado.log vivado_*.backup.jou vivado_*.backup.log
	rm -f hs_err_pid*
	rm -f vivado-project.tcl vivado-gen-post-syn.tcl vivado-gen-post-impl.tcl

# The tool outputs: a netlist, a placed-and-routed checkpoint, a project.
# Rebuilding any of them costs a synthesis or an implementation run --
# minutes to hours -- so they do not belong beside a dump that takes two
# seconds. clean carrying them away is how a netlist got lost.
distclean.vivado:
	rm -rf vivado vivado-project vivado-post-syn vivado-post-impl
