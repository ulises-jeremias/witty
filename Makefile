V ?= v
VFLAGS ?= -cc clang
export VFLAGS
VINIX_TARGET ?= aarch64-vinix
VINIX_PREFIX ?= v-out/$(VINIX_TARGET)
V_BIN := $(shell command -v "$(V)" 2>/dev/null)
BUILD_TOOL := .witty-build/host/witty-build

.PHONY: install fastc check vinix check-vinix patch-v
install: $(BUILD_TOOL)
	VEXE="$(V_BIN)" "$(BUILD_TOOL)" install

fastc: $(BUILD_TOOL)
	VEXE="$(V_BIN)" FASTC="$(FASTC)" "$(BUILD_TOOL)" fastc

# The build tool is compiled once and rebuilt when the compiler, this Makefile, or a file
# it was compiled from changes; V's -dump-files lists the sources for the dependency file.
# Embedded data files are not listed, so build_assets/native is named explicitly, as are the
# tool's own modules, so that a new source file is noticed too.
$(BUILD_TOOL): Makefile $(V_BIN) $(wildcard build_assets/native/*.json tools/build/*.v build_support/*.v buildcfg/*.v)
	@mkdir -p "$(@D)"
	"$(V)" -b c -path "$(CURDIR)|@vlib|@vmodules" -dump-files "$@.files" -o "$@" tools/build
	@{ printf '%s:' '$@'; sed 's/ /\\ /g; s/^/ /' "$@.files" | tr -d '\n'; printf '\n'; \
		sed 's/ /\\ /g; s/$$/:/' "$@.files"; } > "$@.d"
	@rm -f "$@.files"

-include $(BUILD_TOOL).d

check:
	bash .github/scripts/install-ui.sh
	"$(V)" -b c -path "$(CURDIR)|$(CURDIR)/.witty-build/ui-modules|@vlib|@vmodules" -d managed_native -d app_runtime_ui2 -d ui_custom_rendering -check .

vinix:
	"$(V)" -b c -path "$(CURDIR)|@vlib|@vmodules" run tools/build install "-Dtarget=$(VINIX_TARGET)" --prefix "$(VINIX_PREFIX)"

check-vinix:
	"$(V)" -b c -path "$(CURDIR)|@vlib|@vmodules" run tools/build check-vinix "-Dtarget=$(VINIX_TARGET)"

# Apply Witty's V patches to the checkout of the V in use, then rebuild it.
patch-v:
	@set -e; \
	compiler=$$(command -v "$(V)") || { printf 'V executable not found: %s\n' "$(V)" >&2; exit 1; }; \
	compiler=$$(readlink -f "$$compiler"); \
	bash .github/scripts/patch-v.sh "$$(dirname "$$compiler")"
	env -u VEXE $(MAKE) -C "$$(dirname "$$(readlink -f "$$(command -v "$(V)")")")"
