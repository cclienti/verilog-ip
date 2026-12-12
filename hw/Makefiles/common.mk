# Common Makefile parts
# Copyright (C) 2013 Christophe Clienti - All Rights Reserved

# Each project should declare the following variables:
TOP_MODULE           ?= top
TOP_FILE             ?= $(TOP_MODULE).v
TOP_DEPS             ?=

TESTBENCH_MODULE     ?= top_tb
TESTBENCH_FILE       ?= $(TESTBENCH_MODULE).v
TESTBENCH_DEPS       ?=


# Function to retrieve files. MAKEFLAGS is cleared on the recursive
# query: bash completion probes with `make -npq`, and those inherited
# flags turn the sub-make's output into a database dump whose `:`
# tokens then abort rule parsing with "multiple target patterns" --
# which is how half the targets used to vanish from <tab>.
#
# A dependency is a source file or a component directory holding
# project/. A name with a source extension is a file and is kept even
# while it does not exist -- verilower's outputs are listed before their
# first lowering -- so the tool that reads it names it if it never
# appears. Anything else must be a component; one that does not resolve,
# or whose own dependencies fail, comes back as MISSING:<dep>, and
# check-deps stops make on it: the sub-make's error alone was a line in
# the log, and the build went on without the dependency.
get-file = $(shell \
	     deps=$$(realpath $1); \
	     for dep in $2; do \
	       if [ -f $$dep ] || echo $$dep | grep -qE '\.s?vh?$$'; then \
	         deps="$$deps $$(realpath -m $$dep)"; \
	       elif [ -d $$dep/project ] && \
	            sub=$$(MAKEFLAGS= $(MAKE) --no-print-directory -C $$dep/project eval-$3); then \
	         deps="$$deps $$sub"; \
	       else \
	         deps="$$deps MISSING:$$dep"; \
	       fi \
	     done; \
	     echo "$$deps" | tr ' ' '\n' | sort -u | tr '\n' ' ')

check-deps = $(if $(filter MISSING:%,$1),$(error $(patsubst MISSING:%,%,$(filter MISSING:%,$1)): \
               neither a source file nor a component directory with a project/ that resolves))$1

# Gather all module and testbench files. get-file sorts by path, and
# both iverilog and Verilator need a package compiled before the file
# that imports it, so files named *_pkg.sv go first: that suffix is the
# convention for a package, and the only ordering the lists carry.
#
# This is a heuristic, not a dependency sort: among several packages it
# keeps get-file's alphabetical order, so if one package ever imports
# another and sorts after it, compilation fails with "package not
# found". Today no project has more than one package and none import
# another. When that changes, order them here explicitly (or list them
# per project), rather than relying on the name.
pkg-first = $(filter %_pkg.sv,$1) $(filter-out %_pkg.sv,$1)

ALL_TOP_FILES    := $(call pkg-first,$(call check-deps,$(call get-file,$(TOP_FILE),$(TOP_DEPS),ALL_TOP_FILES)))
ALL_TEST_FILES   := $(call pkg-first,$(call check-deps,$(call get-file,$(TESTBENCH_FILE),$(TESTBENCH_DEPS),ALL_TOP_FILES)))
ALL_SOURCE_FILES := $(call pkg-first,$(sort $(ALL_TOP_FILES) $(ALL_TEST_FILES)))


# The waveform viewers, shared by the iverilog and modelsim trace
# targets. Defined once: a second ?= elsewhere with a plainer value used
# to shadow the fonts whenever it was read first.
GTKWAVE ?= gtkwave --rcvar "fontname_signals Monospace 10" --rcvar "fontname_waves Monospace 10"
SURFER  ?= surfer

.PHONY: help clean distclean

# Targets are named <action>.<tool>: the action is what you want done,
# the tool is who does it. Several vendors do the same job here, so the
# tool cannot be left implicit -- that is how one viewer ended up as
# `trace` and the next one as `trace-surfer`.
#
# Each .mk file registers its targets below instead of echoing them from
# its own help:: rule. Echoing put the listing in include order, which
# groups by tool and scatters the same action across the output; one
# rule over one list can sort it, so every sim.* sits next to the others.
#
# An entry is a single shell-quoted word, so a description may contain
# spaces: make drops the list into the command line and the shell splits
# it back on the quotes.
HELP_ENTRIES += 'clean|remove the generated files that rebuild in seconds'
HELP_ENTRIES += 'distclean|also remove project files and tool results (synthesis, place & route)'

help:
	@echo "Targets are named <action>.<tool>. Available here:"
	@echo ""
	@printf '%s\n' $(HELP_ENTRIES) | LC_ALL=C sort -u | awk -F'|' 'NF==2 {printf "  %-25s %s\n", $$1, $$2}'

# Useful to debug makefile variable value
print-%:
	@echo "$* = $($*)"

# Useful to debug makefile variable value
eval-%:
	@echo "$($*)"

# Full Clean rule. The double semicolon allows to call the help target
# in each included .mk file.
distclean:: clean

# Clean rule. The double semicolon allows to call the help target in
# each included .mk file.
clean::
	rm -rf *~ *# ../src/*~ ../src/*# __pycache__
