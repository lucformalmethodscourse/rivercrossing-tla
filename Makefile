# Use the explicit module inventory below for SANY, TLC, PlusCal, and PDF output.
TLA_VERSION ?= v1.8.0
TLA_JAR_URL ?= https://github.com/tlaplus/tlaplus/releases/download/$(TLA_VERSION)/tla2tools.jar
LOCAL_JAR := .tools/tla2tools.jar
TLA2TOOLS_JAR ?= $(LOCAL_JAR)
JAVA ?= java
PDFLATEX ?= pdflatex
WORKERS ?= auto
DEADLOCK ?= off
TLC_FLAGS ?=
BUILD_DIR := .build
# MODULES lists valid source modules, including dependencies and counterexamples.
# MODELS lists the roots with runnable default TLC configurations.
MODULES := BridgeFlashlight FarmerGooseFox
MODELS := $(MODULES)
PLUSCAL_MODULES :=
MODULE_FILES := $(addsuffix .tla,$(MODULES))
MODEL ?= $(firstword $(MODELS))
CONFIG ?= $(MODEL).cfg

.DEFAULT_GOAL := help
.PHONY: help list-modules list-models setup doctor syntax translate require-module check check-all pdf pdf-all clean

help:
	@printf '%s\n' \
	  'make list-modules List source modules for syntax and PDF' \
	  'make list-models  List modules with runnable TLC configurations' \
	  'make setup        Check or download the TLA+ tools JAR' \
	  'make doctor       Check Java and the selected JAR (no download)' \
	  'make syntax       Parse and semantically check all modules' \
	  'make translate    Translate PlusCal into .build/' \
	  'make check        Run TLC (MODEL=$(firstword $(MODELS)) by default)' \
	  'make check-all    Run all listed TLC configurations, even if one fails' \
	  'make pdf          Typeset MODEL into .build/pdf/' \
	  'make pdf-all      Typeset all modules into .build/pdf/' \
	  'make clean        Remove .build/ generated artifacts' \
	  'Variables: TLA2TOOLS_JAR, TLA_VERSION, TLA_JAR_URL, JAVA,' \
	  '           MODEL, CONFIG, WORKERS, DEADLOCK=on|off, TLC_FLAGS, PDFLATEX'

list-modules:
	@printf '%s\n' $(MODULES)

list-models:
	@printf '%s\n' $(MODELS)

setup:
	@if [ ! -f "$(TLA2TOOLS_JAR)" ]; then \
	  if [ "$(TLA2TOOLS_JAR)" != "$(LOCAL_JAR)" ]; then \
	    echo 'TLA2TOOLS_JAR does not exist: $(TLA2TOOLS_JAR)' >&2; exit 1; \
	  fi; \
	  mkdir -p .tools; \
	  tmp=$$(mktemp .tools/tla2tools.jar.XXXXXX) || exit 1; \
	  trap 'rm -f "$$tmp"' EXIT HUP INT TERM; \
	  echo 'Downloading TLA+ tools from $(TLA_JAR_URL)'; \
	  curl -fL '$(TLA_JAR_URL)' -o "$$tmp" && mv "$$tmp" '$(LOCAL_JAR)' || exit 1; \
	fi

doctor:
	@command -v "$(JAVA)" >/dev/null 2>&1 || { echo 'Java not found: $(JAVA)' >&2; exit 1; }
	@"$(JAVA)" -version
	@test -f "$(TLA2TOOLS_JAR)" || { echo 'JAR not found: $(TLA2TOOLS_JAR) (run make setup)' >&2; exit 1; }
	@echo 'TLA+ tools: $(TLA2TOOLS_JAR)'

syntax: setup
	"$(JAVA)" -cp "$(TLA2TOOLS_JAR)" tla2sany.SANY -error-codes $(MODULE_FILES)

translate: $(if $(PLUSCAL_MODULES),setup)
	@if [ -z "$(PLUSCAL_MODULES)" ]; then \
	  echo 'No PlusCal modules to translate'; exit 0; \
	fi; \
	mkdir -p "$(BUILD_DIR)" || exit 1; \
	for module in $(PLUSCAL_MODULES); do \
	  cp "$$module.tla" "$(BUILD_DIR)/$$module.tla" && \
	  "$(JAVA)" -cp "$(TLA2TOOLS_JAR)" pcal.trans -nocfg "$(BUILD_DIR)/$$module.tla" || exit 1; \
	done

require-module:
	@test -n '$(filter $(MODULES),$(MODEL))' && test -f "$(MODEL).tla" || \
	  { echo 'Unknown or missing module: $(MODEL).tla (run make list-modules)' >&2; exit 1; }

# Stage local dependencies so each run has its own translated files, states, and traces.
check: require-module setup
	@case '$(DEADLOCK)' in on|off) ;; *) echo 'DEADLOCK must be on or off' >&2; exit 1;; esac
	@test -f "$(CONFIG)" || { echo 'Configuration not found: $(CONFIG)' >&2; exit 1; }
	@mkdir -p "$(BUILD_DIR)/$(MODEL)"
	@work=$$(mktemp -d "$(BUILD_DIR)/$(MODEL)/run.XXXXXX") || exit 1; \
	cp $(MODULE_FILES) "$$work/" || exit 1; \
	for module in $(PLUSCAL_MODULES); do \
	  "$(JAVA)" -cp "$(TLA2TOOLS_JAR)" pcal.trans -nocfg "$$work/$$module.tla" || exit 1; \
	done; \
	jar=$$(cd "$$(dirname "$(TLA2TOOLS_JAR)")" && pwd)/$$(basename "$(TLA2TOOLS_JAR)"); \
	config="$(CONFIG)"; \
	case "$$config" in /*) ;; *) config="$$PWD/$$config";; esac; \
	echo "TLC run directory: $$work"; \
	cd "$$work" && "$(JAVA)" -XX:+UseParallelGC -cp "$$jar" tlc2.TLC \
	  -workers $(WORKERS) $(if $(filter off,$(DEADLOCK)),-deadlock,) $(TLC_FLAGS) \
	  -metadir states -config "$$config" "$(MODEL).tla"

check-all:
	@status=0; for model in $(MODELS); do \
	  echo "=== $$model ==="; \
	  $(MAKE) --no-print-directory check MODEL="$$model" CONFIG="$$model.cfg" || status=1; \
	done; exit $$status

pdf: require-module setup
	@command -v "$(PDFLATEX)" >/dev/null 2>&1 || { echo 'PDF LaTeX not found: $(PDFLATEX) (install a TeX distribution)' >&2; exit 1; }
	@mkdir -p "$(BUILD_DIR)/pdf"
	@cp "$(MODEL).tla" "$(BUILD_DIR)/pdf/$(MODEL).tla"
	@rm -f "$(BUILD_DIR)/pdf/$(MODEL).pdf"
	@jar=$$(cd "$$(dirname "$(TLA2TOOLS_JAR)")" && pwd)/$$(basename "$(TLA2TOOLS_JAR)"); \
	  cd "$(BUILD_DIR)/pdf" && "$(JAVA)" -cp "$$jar" tla2tex.TLA \
	  -latexCommand '$(PDFLATEX) -interaction=nonstopmode -halt-on-error' \
	  -latexOutputExt pdf "$(MODEL).tla" && test -s "$(MODEL).pdf"
	@echo 'PDF: $(BUILD_DIR)/pdf/$(MODEL).pdf'

pdf-all:
	@status=0; for model in $(MODULES); do \
	  echo "=== $$model ==="; \
	  $(MAKE) --no-print-directory pdf MODEL="$$model" || status=1; \
	done; exit $$status

clean:
	rm -rf "$(BUILD_DIR)"
