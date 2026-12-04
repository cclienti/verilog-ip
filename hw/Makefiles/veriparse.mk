VERIPARSE_MK_DIR  := $(realpath $(dir $(lastword $(MAKEFILE_LIST))))

# Every veriparse tool runs from one pinned release, installed in a
# micromamba prefix environment local to the repository and created on
# first use, as verilator.mk does for Verilator. The release ships one
# conda package per platform on GitHub, not on a public channel: it is
# downloaded into a local channel, indexed, and installed from there
# with conda-forge beside it, which is what resolves its runtime
# dependencies -- installing the .conda file directly skips them and the
# tools fail to start. That first run needs network access.
#
# Bumping VERIPARSE_VERSION reinstalls on the next use: the target is the
# package's own conda-meta record, so it names the version. Override
# VERIFLAT, VERIOBF or VERILOWER to use another build, a development
# checkout for instance; the environment is then never created.
MAMBA                  ?= micromamba
VERIPARSE_VERSION      ?= v2.2.2
VERIPARSE_BUILD        ?= 0
VERIPARSE_ENV_DIR      ?= $(VERIPARSE_MK_DIR)/.veriparse-env
VERIPARSE_CHANNEL_DIR  ?= $(VERIPARSE_MK_DIR)/.veriparse-channel
VERIPARSE_INDEX_ENV    ?= $(VERIPARSE_MK_DIR)/.veriparse-index-env
VERIPARSE_RELEASES     ?= https://github.com/cclienti/veriparse/releases/download

# Simple on purpose: the stamp rule's target and the order-only
# prerequisites expand it while the makefile is read, on every make
# invocation, and a recursive definition re-ran both uname calls at
# each expansion -- ten processes for a plain `make help`.
# The machine name needs no mapping on ARM: macOS reports arm64 and
# Linux aarch64, which are conda's osx-arm64 and linux-aarch64.
VERIPARSE_SUBDIR       := $(shell uname -s | sed 's/^Linux$$/linux/; s/^Darwin$$/osx/')-$(shell \
                            uname -m | sed 's/^x86_64$$/64/')
VERIPARSE_PKG           = veriparse-$(VERIPARSE_VERSION)-$(subst -,_,$(VERIPARSE_SUBDIR))_$(VERIPARSE_BUILD)
VERIPARSE_STAMP         = $(VERIPARSE_ENV_DIR)/conda-meta/$(VERIPARSE_PKG).json

VERIPARSE_RUN           = $(MAMBA) run -p $(VERIPARSE_ENV_DIR)
VERIFLAT               ?= $(VERIPARSE_RUN) veriflat
VERIOBF                ?= $(VERIPARSE_RUN) veriobf
VERILOWER              ?= $(VERIPARSE_RUN) verilower

# The environment as a prerequisite of the targets running $1, empty
# when $1 was overridden away from it.
veriparse-env-dep       = $(if $(findstring $(VERIPARSE_ENV_DIR),$1),$(VERIPARSE_STAMP))

VERIFLAT_FLAGS    += --seed 0
VERIOBF_FLAGS     += --id-length 16 --seed 0

# veriflat preprocesses the sources itself, each file as a compilation
# unit of its own, with the include path iverilog.mk gives the
# simulator: the directory of every source. A separate iverilog -E pass
# into preproc/ handled .v files only, so a design holding a lowered
# FSM, always .sv, could not be flattened.
#
# A SystemVerilog source makes the whole flow SystemVerilog: veriflat
# and veriobf both reject it without --sv, and once given --sv they
# write every port back as `input wire logic`, the .v modules' included.
# So --sv is passed only when an input ends in .sv, and the outputs then
# take the .sv extension, since the simulator and synthesis tools pick
# the dialect from it. The flag is kept out of the FLAGS variables,
# which a command line replaces.
VERIFLAT_INPUTS    = $(ALL_TOP_FILES)
VERIFLAT_INC_FLAGS = $(foreach DIR,$(VERIFLAT_INPUTS),-I$(dir $(DIR)))
VERIPARSE_SV_FLAG  = $(if $(filter %.sv,$(VERIFLAT_INPUTS)),--sv)
VERIPARSE_OUT_EXT  = $(if $(VERIPARSE_SV_FLAG),.sv,.v)

VERIFLAT_OUTPUT    = $(TOP_MODULE)_flat$(VERIPARSE_OUT_EXT)
VERIOBF_INPUT      = $(VERIFLAT_OUTPUT)
VERIOBF_OUTPUT     = $(TOP_MODULE)_obf$(VERIPARSE_OUT_EXT)

# verilower compiles an `initial` process marked (* veriparse_fsm *)
# into the explicit state machine. A project lists the lowered files it
# keeps in VERILOWER_OUTPUTS; each <module>.sv is lowered from the
# behavioural source beside it, <module>.beh.sv, whose module carries the
# same name. Both are committed: simulation and synthesis read the
# lowered file like any hand-written one and need no environment, and a
# diff shows what the tool changed. lower.verilower regenerates them,
# check.verilower fails when one is stale or was edited by hand, and
# neither clean nor distclean removes them.
#
# VERILOWER_DEPS are extra sources handed to every lowering -- the
# packages a behavioural source imports. VERILOWER_FLAGS reaches every
# invocation: -p for a parameter map, -I, -D.
VERILOWER_OUTPUTS ?=
VERILOWER_SRC_EXT ?= .beh.sv
VERILOWER_DEPS    ?=
VERILOWER_FLAGS   += --sv

# verilower emits the module alone and drops the source's licence
# header, so the banner of every lowered file states the licence and
# points to the source for the copyright notice. Static rather than
# copied from the source: every file in the tree carries the same
# identifier, and a project under another licence overrides it here.
VERILOWER_LICENSE ?= CERN-OHL-P-2.0

# Shell function lowering $1 into $2, plus the state map $2.fsm.json.
# The tool writes both files as temporaries, and the bannered RTL is
# assembled in a third one renamed over $2, so neither a failed run nor
# a parallel reader ever sees a committed file truncated. The tool's
# temporaries are still tested: releases before v2.1.1 exit 0 without
# writing anything when an output directory does not exist, and
# VERILOWER may point to one.
# The banner names the tool version as the tool reports it, which an
# override would otherwise misstate.
VERILOWER_FN = lower() { \
	  top=$$(basename $$2 .sv); \
	  ver=$$($(VERILOWER) --version 2>/dev/null | head -1); \
	  mkdir -p $$(dirname $$2) && rm -f $$2.tmp $$2.new $$2.fsm.json.tmp && \
	  $(VERILOWER) $(VERILOWER_FLAGS) -t $$top --state-map $$2.fsm.json.tmp -o $$2.tmp $$1 $(VERILOWER_DEPS) && \
	  test -s $$2.tmp && test -s $$2.fsm.json.tmp && \
	  { printf '%s\n' \
	      '// SPDX-License-Identifier: $(VERILOWER_LICENSE)' \
	      "// Generated by verilower $$ver from $$(basename $$1), which carries the" \
	      '// copyright notice and licence terms. Edit that file and run' \
	      '// make lower.verilower, never this one.' ''; \
	    cat $$2.tmp; } > $$2.new && \
	  mv -f $$2.new $$2 && \
	  mv -f $$2.fsm.json.tmp $$2.fsm.json && \
	  rm -f $$2.tmp; \
	}


.PHONY: flatten.veriparse obfuscate.veriparse env.veriparse clean.veriparse
.PHONY: lower.verilower check.verilower

HELP_ENTRIES += 'flatten.veriparse|flatten the design'
HELP_ENTRIES += 'obfuscate.veriparse|obfuscate the flattened design'
HELP_ENTRIES += 'env.veriparse|create the micromamba env holding veriparse $(VERIPARSE_VERSION)'
ifneq ($(VERILOWER_OUTPUTS),)
HELP_ENTRIES += 'lower.verilower|regenerate the committed FSMs from their $(VERILOWER_SRC_EXT) sources; lower.verilower/<output> for one'
HELP_ENTRIES += 'check.verilower|fail when a committed FSM differs from a fresh lowering; -k lists every stale one'
endif

# The source and the module name are both derived by stripping .sv, so
# any other name would reach verilower as a source that does not exist.
ifneq ($(filter-out %.sv,$(VERILOWER_OUTPUTS)),)
$(error VERILOWER_OUTPUTS: $(filter-out %.sv,$(VERILOWER_OUTPUTS)) does not end in .sv)
endif

# The index environment only serves this recipe and weighs more than
# the tool environment, so it goes once the channel is indexed. The
# channel stays: it is a few megabytes, and the next version is added
# beside it.
$(VERIPARSE_STAMP):
	mkdir -p $(VERIPARSE_CHANNEL_DIR)/$(VERIPARSE_SUBDIR)
	curl -sSfL -o $(VERIPARSE_CHANNEL_DIR)/$(VERIPARSE_SUBDIR)/$(VERIPARSE_PKG).conda \
	     $(VERIPARSE_RELEASES)/$(VERIPARSE_VERSION)/$(VERIPARSE_PKG).conda
	$(MAMBA) create -y -q -p $(VERIPARSE_INDEX_ENV) -c conda-forge conda-index
	$(MAMBA) run -p $(VERIPARSE_INDEX_ENV) python -m conda_index $(VERIPARSE_CHANNEL_DIR)
	$(MAMBA) env remove -y -q -p $(VERIPARSE_INDEX_ENV)
	$(MAMBA) create -y -q -p $(VERIPARSE_ENV_DIR) \
	     -c file://$(VERIPARSE_CHANNEL_DIR) -c conda-forge 'veriparse=$(VERIPARSE_VERSION)'
	@test -f $@ || { echo "veriparse installed, but $@ is missing"; exit 1; }

env.veriparse: $(VERIPARSE_STAMP)

obfuscate.veriparse: $(VERIOBF_OUTPUT)

flatten.veriparse: $(VERIFLAT_OUTPUT)

$(VERIOBF_OUTPUT): $(VERIOBF_INPUT) | $(call veriparse-env-dep,$(VERIOBF))
	@$(VERIOBF) $(VERIPARSE_SV_FLAG) $(VERIOBF_FLAGS) --output $@ $^

# Flattens on every call, as lower.verilower lowers. Besides the sources,
# the netlist depends on what no prerequisite carries: the `include'd
# files veriflat resolves on its own, the tool version and
# VERIFLAT_FLAGS. With the sources alone as prerequisites, an edited
# header or a veriparse bump answered "Nothing to be done" and kept the
# old netlist. A run takes 0.25 s for smalldiv and 0.8 s for
# hynoc_router_5p; a dependency file from veriflat, as gcc -MD writes,
# would cover the headers only. The obfuscated output follows, since it
# depends on this one.
.PHONY: veriparse.force

$(VERIFLAT_OUTPUT): veriparse.force | $(call veriparse-env-dep,$(VERIFLAT))
	@$(VERIFLAT) $(VERIPARSE_SV_FLAG) $(VERIFLAT_FLAGS) $(VERIFLAT_INC_FLAGS) \
	    --output $@ --top-module $(TOP_MODULE) $(VERIFLAT_INPUTS)

# Lowers every source on each call. A file rule from .beh.sv to .sv
# compared mtimes, and the lowering also depends on what no mtime
# carries: the tool version and VERILOWER_FLAGS. After a bump of either,
# or whenever the .sv was the newer file, check.verilower failed and the
# lower.verilower it prescribes answered "Nothing to be done". The .sv is
# no make target at all, so nothing else can trigger a lowering either.
#
# One phony target per output rather than a loop in one recipe, so that
# make -j still lowers them in parallel. An explicit rule, not a pattern
# one: the names carry the output's directory, and a pattern without a
# slash would be matched against the file part only.
VERILOWER_JOBS = $(addprefix lower.verilower/,$(VERILOWER_OUTPUTS))

.PHONY: $(VERILOWER_JOBS)

lower.verilower: $(VERILOWER_JOBS)

$(VERILOWER_JOBS): | $(call veriparse-env-dep,$(VERILOWER))
	@$(VERILOWER_FN); out=$(patsubst lower.verilower/%,%,$@); \
	lower $${out%.sv}$(VERILOWER_SRC_EXT) $$out

# Lowers each source again into a scratch directory of its own, under
# the same file name -- the module name is taken from it -- and compares
# both the RTL and the state map with the committed pair. One phony
# target per output, as for lower.verilower, so make -j checks them in
# parallel; a directory each, so two outputs sharing a file name in
# different directories cannot overwrite each other's fresh copy. The
# diffs are gathered and printed in one write, so that parallel jobs do
# not interleave them line by line. make stops at the first stale file;
# make -k reports them all. A source that fails to lower is reported as
# such: lower.verilower would fail on it the same way. The trap removes
# the scratch directory on every exit, an interrupt included.
VERILOWER_CHECKS = $(addprefix check.verilower/,$(VERILOWER_OUTPUTS))

.PHONY: $(VERILOWER_CHECKS)

check.verilower: $(VERILOWER_CHECKS)
	@echo "verilower: $(words $(VERILOWER_OUTPUTS)) committed FSM(s) up to date"

$(VERILOWER_CHECKS): | $(call veriparse-env-dep,$(VERILOWER))
	@$(VERILOWER_FN); out=$(patsubst check.verilower/%,%,$@); \
	src=$${out%.sv}$(VERILOWER_SRC_EXT); \
	tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; trap 'exit 130' INT TERM; \
	fresh=$$tmp/$$(basename $$out); \
	if ! lower $$src $$fresh; then \
	  echo "verilower: failed to lower $$src"; exit 1; \
	fi; \
	d=$$({ diff -u $$out $$fresh; r=$$?; \
	       diff -u $$out.fsm.json $$fresh.fsm.json || r=1; exit $$r; }) || \
	{ printf '%s\n' $${d:+"$$d"} "verilower: $$out out of date, run make lower.verilower"; exit 1; }

clean:: clean.veriparse

# The lowered files are committed and stay. So does the environment,
# shared by every project; drop it with
# `$(MAMBA) env remove -p $(VERIPARSE_ENV_DIR)`.
# Both extensions go, so that an output of the dialect a project no
# longer has does not outlive it, and so does the preproc/ directory
# the iverilog -E pass used to leave behind.
clean.veriparse:
	rm -rf $(addprefix $(TOP_MODULE)_obf,.v .sv) $(VERIOBF_TESTBENCH) veriobf.log
	rm -rf preproc $(addprefix $(TOP_MODULE)_flat,.v .sv) $(VERIFLAT_TESTBENCH) veriflat.log
	rm -f $(addsuffix .tmp,$(VERILOWER_OUTPUTS)) $(addsuffix .new,$(VERILOWER_OUTPUTS)) \
	      $(addsuffix .fsm.json.tmp,$(VERILOWER_OUTPUTS))
