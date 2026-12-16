# Root Makefile (BOOT-02): the commands of AGENTS.md Section 6.
#
# Every recipe is one or two plain commands; `make -n <target>` prints them, so
# they can also be run by hand (notes/BOOT-02.md has the Windows route).
# A target for work that does not exist yet is a stub: it calls the entry point in
# the owning lane's folder, which stops with "not implemented yet: <task ID>".
# That task fills in the entry point. Do not build a second mechanism beside it.
# This file and scripts/ belong to BOOT; propose a new target in your task note.

PYTHON ?= python
SWIFT ?= swift
BASE ?= origin/main
PIP = $(PYTHON) -m pip
RUFF = $(PYTHON) -m ruff
PYTEST = $(PYTHON) -m pytest -q

.DEFAULT_GOAL := help

# --- Python lanes (PLAN.md Section 3) ---------------------------------------------
# LINT_<lane>: what ruff checks. PKG_<lane>: the package that setup installs.
# TESTS_<lane>: what pytest runs; its first folder says whether the lane is active.
# REQS_<lane>: a requirements file that setup also installs, for a lane with no
# package. A lane joins CI once its tests folder exists; until then
# `make ci-<lane>` names the task that adds it (TODO_<lane>).

PY_LANES := boot ml ref srv gr vlm ev as

# contracts/ (BOOT-03): the tests run validate.py over every contract and fixture.
LINT_boot := scripts contracts
TESTS_boot := scripts/tests contracts/tests
REQS_boot := contracts/requirements.txt

LINT_ml := ml
PKG_ml := ml
TESTS_ml := ml/tests

LINT_ref := pyref
PKG_ref := pyref
TESTS_ref := pyref/tests

LINT_srv := server --extend-exclude server/graph_builder,server/vlm
PKG_srv := server
TESTS_srv := server/tests

LINT_gr := server/graph_builder
PKG_gr := server/graph_builder
TESTS_gr := server/graph_builder/tests
TODO_gr := GR-01

LINT_vlm := server/vlm
PKG_vlm := server/vlm
TESTS_vlm := server/vlm/tests
TODO_vlm := VLM-01

LINT_ev := eval
PKG_ev := eval
TESTS_ev := eval/tests

LINT_as := tools
PKG_as := tools/mat
TESTS_as := tools/mat/tests

# Lanes with no code, now or planned (PLAN.md Section 3).
NO_CODE_LANES := hw data int st doc

PY_LINT_PATHS := scripts contracts ml pyref server eval tools
ACTIVE_PY_LANES = $(foreach l,$(PY_LANES),$(if $(wildcard $(firstword $(TESTS_$(l)))/.),$(l)))

.PHONY: help setup setup-tools setup-swift test-core test-ml test-server \
	lint lint-python lint-swift mat assets replay export ios-gen \
	ci-core ci-ios ci-lanes check-pr check-log-schema \
	$(addprefix setup-,$(PY_LANES)) $(addprefix ci-,$(PY_LANES) $(NO_CODE_LANES))

help:
	@echo "make setup                         install the pinned tools and every package"
	@echo "make test-core                      swift test in core/"
	@echo "make test-ml                        pytest for ml/ and pyref/"
	@echo "make test-server                    pytest for server/, VLM and GPU mocked"
	@echo "make lint                           ruff (Python) and swift format (core/)"
	@echo "make mat                            mat PDF and marker map (AS-01)"
	@echo "make assets                         Blender assets and manifest (AS-02)"
	@echo "make replay CLIP=<dir> GRAPH=<file> recording to metrics (REF-05)"
	@echo "make export MODEL=<name>            ONNX and Core ML with a model card (ML-12)"
	@echo "make ios-gen                        Xcode project from ios/project.yml (macOS)"
	@echo "make ci-<lane>                      everything CI runs for one lane:"
	@echo "                                    $(PY_LANES) core ios $(NO_CODE_LANES)"
	@echo "make check-pr [BASE=origin/main]    scripts/check_pr.py on this branch"
	@echo "make check-log-schema               core session logs against C6 (needs setup-boot)"

# --- Setup ------------------------------------------------------------------------

setup: setup-tools $(addprefix setup-,$(PY_LANES)) setup-swift

setup-tools:
	$(PIP) install -r requirements-dev.txt

$(addprefix setup-,$(PY_LANES)): setup-%: setup-tools
	$(if $(REQS_$*),$(PIP) install -r $(REQS_$*))
	$(if $(wildcard $(PKG_$*)/pyproject.toml),$(PIP) install -e "./$(PKG_$*)[test]",@echo "setup-$*: no Python package to install yet")

setup-swift:
	@if command -v $(SWIFT) >/dev/null 2>&1; then \
	  $(SWIFT) package resolve --package-path core; \
	else \
	  echo "setup-swift: $(SWIFT) not found, skipped; CI builds and tests core/"; \
	fi

# --- Tests and lint ---------------------------------------------------------------

test-core:
	$(SWIFT) test --package-path core

test-ml:
	$(PYTEST) $(TESTS_ml)
	$(PYTEST) $(TESTS_ref)

test-server:
	@for t in $(TESTS_srv) $(TESTS_gr) $(TESTS_vlm); do \
	  if [ -d "$$t" ]; then echo "$(PYTEST) $$t"; $(PYTEST) "$$t" || exit 1; fi; \
	done

lint: lint-python lint-swift

lint-python:
	$(RUFF) check $(PY_LINT_PATHS)
	$(RUFF) format --check $(PY_LINT_PATHS)

# Sources and tests only: core/Package.swift is the manifest, not guidance logic.
lint-swift:
	$(SWIFT) format lint --strict --recursive core/Sources core/Tests

# --- Lane entry points (stubs until their task lands) -----------------------------

mat:
	$(PYTHON) -m anchor_mat $(ARGS)

assets:
	$(PYTHON) tools/blender/build_assets.py $(ARGS)

replay:
	@if [ -z "$(CLIP)" ] || [ -z "$(GRAPH)" ]; then \
	  echo "usage: make replay CLIP=<folder> GRAPH=<file>"; exit 2; fi
	$(PYTHON) -m anchor_pyref.replay --clip "$(CLIP)" --graph "$(GRAPH)"

export:
	@if [ -z "$(MODEL)" ]; then echo "usage: make export MODEL=<name>"; exit 2; fi
	$(PYTHON) -m anchor_ml.export --model "$(MODEL)"

ios-gen:
	@if [ "$$(uname -s)" != Darwin ]; then \
	  echo "ios-gen: macOS only; CI generates and builds the app in .github/workflows/ios-build.yml"; \
	  exit 1; fi
	xcodegen generate --spec ios/project.yml

# --- CI, one target per lane ------------------------------------------------------

$(addprefix ci-,$(PY_LANES)): ci-%:
	@if [ ! -d "$(firstword $(TESTS_$*))" ]; then \
	  echo "ci-$*: not implemented yet: $(TODO_$*) (it adds $(TESTS_$*)/)"; exit 1; fi
	$(RUFF) check $(LINT_$*)
	$(RUFF) format --check $(LINT_$*)
	$(PYTEST) $(TESTS_$*)

ci-core: test-core lint-swift

ci-ios:
	@echo "ci-ios: the app builds on macOS only, in .github/workflows/ios-build.yml (IOS lane)."
	@echo "ci-ios: not implemented yet as a make target: IOS-01"
	@exit 1

$(addprefix ci-,$(NO_CODE_LANES)): ci-%:
	@echo "ci-$*: this lane has no code (PLAN.md Section 3); nothing to check"

# Contract C6 (CORE-08): the session logs that AnchorCore writes, line by line,
# against contracts/log.schema.json. The entry point is the CORE lane's script; it
# needs Python and jsonschema, so ci.yml runs it in the ci-boot job, not in ci-core
# (a Swift container). It runs on every pull request, since a change to the writer
# or to the contract can break it.
check-log-schema:
	$(RUFF) check core/Tests/SessionLog
	$(RUFF) format --check core/Tests/SessionLog
	$(PYTHON) core/Tests/SessionLog/check_schema.py

# The Python lanes that CI runs (.github/workflows/ci.yml): those with tests.
ci-lanes:
	@echo $(ACTIVE_PY_LANES)

check-pr:
	$(PYTHON) scripts/check_pr.py --base $(BASE)
