V ?= v
VFLAGS ?= -cc clang
export VFLAGS
VINIX_TARGET ?= aarch64-vinix
VINIX_PREFIX ?= v-out/$(VINIX_TARGET)

.PHONY: install fastc check vinix check-vinix patch-v
install:
	"$(V)" -path "$(CURDIR)|@vlib|@vmodules" run tools/build install

fastc:
	VEXE="$(V)" FASTC="$(FASTC)" "$(V)" -path "$(CURDIR)|@vlib|@vmodules" run tools/build fastc

check:
	bash .github/scripts/install-ui.sh
	"$(V)" -path "$(CURDIR)|$(CURDIR)/.witty-build/ui-modules|@vlib|@vmodules" -d managed_native -d app_runtime_ui2 -d ui_custom_rendering -check .

vinix:
	"$(V)" -path "$(CURDIR)|@vlib|@vmodules" run tools/build install "-Dtarget=$(VINIX_TARGET)" --prefix "$(VINIX_PREFIX)"

check-vinix:
	"$(V)" -path "$(CURDIR)|@vlib|@vmodules" run tools/build check-vinix "-Dtarget=$(VINIX_TARGET)"

# Apply Witty's V patches to the checkout of the V in use, then rebuild it.
patch-v:
	@set -e; \
	compiler=$$(command -v "$(V)") || { printf 'V executable not found: %s\n' "$(V)" >&2; exit 1; }; \
	compiler=$$(readlink -f "$$compiler"); \
	bash .github/scripts/patch-v.sh "$$(dirname "$$compiler")"
	env -u VEXE $(MAKE) -C "$$(dirname "$$(readlink -f "$$(command -v "$(V)")")")"
