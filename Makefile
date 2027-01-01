EMACS ?= emacs
BLOOD_DIR ?= $(abspath ../blood-upstream)
ELPA_TOOLS ?= $(abspath ../elpa)

.PHONY: check check-corpus benchmark check-install

check:
	@set -eu; \
	version=$$(sed -n 's/^;; Version: //p' blood-mode.el); \
	if ! test -n "$$version" || ! grep -Fq "][https://img.shields.io/badge/version-$$version-176B62.svg]]" README.org; then \
	  echo "README version badge must match blood-mode.el" >&2; exit 1; \
	fi; \
	tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	cp blood-mode.el "$$tmp/"; \
	"$(EMACS)" -Q --batch -L "$$tmp" --eval '(setq byte-compile-error-on-warn t)' \
	  -f batch-byte-compile "$$tmp/blood-mode.el"; \
	"$(EMACS)" -Q --batch -L "$$tmp" -l test/blood-mode-test.el -f ert-run-tests-batch-and-exit

check-corpus:
	"$(EMACS)" -Q --batch -l ./blood-mode.el -l test/corpus.el "$(BLOOD_DIR)"

benchmark:
	@"$(EMACS)" -Q --batch -l ./blood-mode.el -l docs/perf/bench.el "$(BLOOD_DIR)"

check-install:
	@set -eu; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	$(MAKE) install-emacs EMACS_CONFIG="$$tmp" DEV=1; \
	$(MAKE) check-emacs EMACS_CONFIG="$$tmp"; \
	"$(EMACS)" -Q --batch -l test/install.el "$$tmp"

-include $(ELPA_TOOLS)/package.mk
