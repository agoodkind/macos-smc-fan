SWIFT_MK_BASE_URL ?= https://raw.githubusercontent.com/agoodkind/swift-makefile/main

ifeq ($(strip $(SWIFT_MK_BIN)),)
override SWIFT_MK_BIN := .make/swift-mk
endif

# Skip installation when Make reads the rules again to check for recipe conflicts.
ifneq ($(_SWIFT_MK_VALIDATE_PARSE),1)

# Quote each argument so paths can contain spaces and single quotes.
override _swift_mk_arg = '$(subst ','"'"',$(1))'

# Keep command output visible. Make reads only the exit status.
override _swift_mk_run = $(shell { $(1); } >&2; echo $$?)

override _swift_mk_script := .make/swift-mk-bootstrap.sh
override _swift_mk_source := scripts/$(notdir $(_swift_mk_script))
override _swift_mk_present := $(shell test -s $(_swift_mk_script) && echo yes)
override _swift_mk_fetch :=

# Offline builds must use the installed script, even in a development checkout.
ifeq ($(_SWIFT_MK_PROVISIONED),1)
  ifeq ($(_swift_mk_present),)
    $(error offline mode requires a nonempty $(_swift_mk_script))
  endif
else ifneq ($(strip $(SWIFT_MK_DEV_DIR)),)
  # Copy the latest local edits on every development build.
  override _swift_mk_local := $(SWIFT_MK_DEV_DIR)/$(_swift_mk_source)
  override _swift_mk_fetch := cp $(call _swift_mk_arg,$(_swift_mk_local))
else ifeq ($(_swift_mk_present),)
  # Download the script only if the local copy is missing or empty.
  override _swift_mk_url := $(SWIFT_MK_BASE_URL)/$(_swift_mk_source)
  override _swift_mk_curl := curl -fsSL --connect-timeout 5 --max-time 30
  override _swift_mk_fetch := $(_swift_mk_curl) $(call _swift_mk_arg,$(_swift_mk_url)) -o
endif

# Replace the installed script only after the copy or download produces a nonempty file.
ifneq ($(_swift_mk_fetch),)
  override _swift_mk_stage := mkdir -p .make && mktemp $(_swift_mk_script).XXXXXXXX
  override _swift_mk_tmp := $(shell $(_swift_mk_stage) || echo "exit $$?" >&2)
  ifeq ($(_swift_mk_tmp),)
    $(error cannot create a temporary file for $(_swift_mk_script))
  endif

  override _swift_mk_write := $(_swift_mk_fetch) $(_swift_mk_tmp)
  override _swift_mk_save := test -s $(_swift_mk_tmp) && mv $(_swift_mk_tmp) $(_swift_mk_script)
  override _swift_mk_status := $(call _swift_mk_run,$(_swift_mk_write) && $(_swift_mk_save))
  ifneq ($(_swift_mk_status),0)
    $(shell rm -f $(_swift_mk_tmp))
    $(error cannot install $(_swift_mk_script) (exit $(_swift_mk_status)))
  endif
endif

# GNU Make 3.81 exports settings to recipes, but its shell function needs them explicitly.
override _swift_mk_bootstrap_keys := SWIFT_MK_DEV_DIR SWIFT_MK_BIN _SWIFT_MK_PROVISIONED
override _swift_mk_bootstrap_keys += SWIFT_MK_RELEASE_BASE SWIFT_MK_API_REPO
export $(_swift_mk_bootstrap_keys)
override _swift_mk_env := $(foreach key,$(_swift_mk_bootstrap_keys),$(key)=$(call _swift_mk_arg,$($(key))))

# The script installs or verifies the binary before the binary writes the shared rules.
override _swift_mk_status := $(call _swift_mk_run,$(_swift_mk_env) bash $(_swift_mk_script))
ifneq ($(_swift_mk_status),0)
  $(error $(_swift_mk_script) exited $(_swift_mk_status))
endif

override _swift_mk_binary := $(call _swift_mk_arg,$(SWIFT_MK_BIN))
override _swift_mk_status := $(call _swift_mk_run,$(_swift_mk_binary) provision-bundle)
ifneq ($(_swift_mk_status),0)
  $(error swift-mk could not provision .make/swift.mk (exit $(_swift_mk_status)))
endif

endif

include .make/swift.mk
