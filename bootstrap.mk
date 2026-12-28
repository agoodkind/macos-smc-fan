SWIFT_MK_BASE_URL ?= https://raw.githubusercontent.com/agoodkind/swift-makefile/main
ifeq ($(strip $(SWIFT_MK_BIN)),)
override SWIFT_MK_BIN := .make/swift-mk
endif
override _swift_mk_script := .make/swift-mk-bootstrap.sh
override _swift_mk_arg = '$(subst ','"'"',$(1))'

ifneq ($(_SWIFT_MK_VALIDATE_PARSE),1)
ifeq ($(_SWIFT_MK_PROVISIONED),1)
ifeq ($(shell test -s "$(_swift_mk_script)" && echo ok),)
$(error offline mode requires a nonempty $(_swift_mk_script))
endif
else
override _swift_mk_get_script := $(shell \
	set -e; tmp=""; \
	trap 'status=$$?; if test "$$status" != 0; then echo "swift-mk: script installation exited $$status" >&2; fi; if test -n "$$tmp"; then rm -f "$$tmp"; fi' EXIT; \
	mkdir -p .make; \
	file=$(_swift_mk_script); \
	if test -n $(call _swift_mk_arg,$(SWIFT_MK_DEV_DIR)) || ! test -s "$$file"; then \
		tmp=$$(mktemp "$$file.XXXXXXXX"); \
		if test -n $(call _swift_mk_arg,$(SWIFT_MK_DEV_DIR)); then \
			cp $(call _swift_mk_arg,$(SWIFT_MK_DEV_DIR))/scripts/swift-mk-bootstrap.sh "$$tmp"; \
		else \
			curl -fsSL --connect-timeout 5 --max-time 30 $(call _swift_mk_arg,$(SWIFT_MK_BASE_URL))/scripts/swift-mk-bootstrap.sh -o "$$tmp"; \
		fi; \
		test -s "$$tmp"; mv "$$tmp" "$$file"; \
	fi; echo ok)
ifneq ($(_swift_mk_get_script),ok)
$(error cannot install $(_swift_mk_script))
endif
endif

override _swift_mk_bootstrap_keys := SWIFT_MK_DEV_DIR SWIFT_MK_BIN SWIFT_MK_RELEASE_TAG \
	SWIFT_MK_RELEASE_BASE SWIFT_MK_API_REPO _SWIFT_MK_PROVISIONED
override _swift_mk_ready := $(shell \
	set -e; trap 'status=$$?; if test "$$status" != 0; then echo "swift-mk: provisioning exited $$status" >&2; fi' EXIT; \
	$(foreach key,$(_swift_mk_bootstrap_keys),$(key)=$(call _swift_mk_arg,$($(key)))) \
	bash "$(_swift_mk_script)" >&2; \
	$(call _swift_mk_arg,$(SWIFT_MK_BIN)) provision-bundle >&2; echo ok)
ifneq ($(_swift_mk_ready),ok)
$(error swift-mk could not provision .make/swift.mk)
endif
endif
include .make/swift.mk
