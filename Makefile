-include Config/local.xcconfig

CONFIGURATION ?= Release
BUILD_DIR ?= build
PRODUCTS_DIR ?= Products

HELPER_BUNDLE_ID ?= io.goodkind.smcfanhelper

# swift-mk sets build signing through XCODE_XCCONFIG_FILE using CODE_SIGN_IDENTITY
# and DEVELOPMENT_TEAM from local settings. Use its toolchain commands for generation and builds.
# Defer expansion of SWIFT_GENERATE_CMD until swift.mk defines SWIFT_MK_BIN.
SWIFT_MK_BUILD_VARIANT := $(CONFIGURATION)
SWIFT_MK_RELEASE_TAG := 26.12.28-pre.202612280626+a61ef25
SWIFT_MK_BUILD_PRODUCTS := Products/SMCFanHelper.app Products/smcfan
SWIFT_MK_DERIVED_DATA := $(BUILD_DIR)
SMC_GENERATOR := xcodegen
SWIFT_GENERATE_CMD = "$(SWIFT_MK_BIN)" toolchain generate --generator $(SMC_GENERATOR)
SWIFT_BUILD_CMD := $(MAKE) _SWIFT_MK_PROVISIONED=1 build-local
# Release jobs supply RELEASE_TAG and notarize signed app archives.
SWIFT_MK_RELEASE_BUILD_CMD := $(MAKE) _SWIFT_MK_PROVISIONED=1 build-local && ditto -c -k --keepParent Products/SMCFanHelper.app dist/SMCFanHelper-$$RELEASE_TAG.zip
SWIFT_CLEAN_CMD := rm -rf $(BUILD_DIR) $(PRODUCTS_DIR) SMCFanApp.xcodeproj
SWIFT_TEST_CMD = "$(SWIFT_MK_BIN)" toolchain swiftpm test
SWIFT_DEPLOY_CMD := $(MAKE) _SWIFT_MK_PROVISIONED=1 install-helper
# swift-mk checks logging and derives dead-code coverage from generated Xcode schemes
# and platforms. It also sets compiler options required for indexing.
SWIFT_XCODE_PROJECT := SMCFanApp.xcodeproj
SWIFT_XCODE_GENERATOR := $(SMC_GENERATOR)
SWIFT_XCODE_COVERAGE_CONFIGURATION := $(CONFIGURATION)

include bootstrap.mk

.PHONY: test-pool-failure
test-pool-failure:
ifeq ($(RUNNER_ENVIRONMENT),self-hosted)
	@echo "Testing the GitHub-hosted retry after a pool failure."
	@false
else
	@echo "Running verification on the GitHub-hosted runner."
endif

.PHONY: build-local generate-project install-helper uninstall-helper \
	test-integration

# macos-fan-curve uses generate-project when building helper artifacts.
generate-project:
	"$(SWIFT_MK_BIN)" toolchain generate --generator $(SMC_GENERATOR)

# swift-mk exports XCODE_XCCONFIG_FILE before building either scheme.
build-local:
	"$(SWIFT_MK_BIN)" toolchain build --generator $(SMC_GENERATOR) \
		--project SMCFanApp.xcodeproj \
		--scheme SMCFanHelper \
		--configuration $(CONFIGURATION) \
		--derived-data-path $(BUILD_DIR) \
		ONLY_ACTIVE_ARCH=YES
	"$(SWIFT_MK_BIN)" toolchain build --generator $(SMC_GENERATOR) \
		--project SMCFanApp.xcodeproj \
		--scheme smcfan \
		--configuration $(CONFIGURATION) \
		--derived-data-path $(BUILD_DIR) \
		ONLY_ACTIVE_ARCH=YES
	@mkdir -p $(PRODUCTS_DIR)
	@cp -R "$(BUILD_DIR)/Build/Products/$(CONFIGURATION)/SMCFanHelper.app" "$(PRODUCTS_DIR)/"
	@cp "$(BUILD_DIR)/Build/Products/$(CONFIGURATION)/smcfan" "$(PRODUCTS_DIR)/"

install-helper: uninstall-helper
	@echo "Installing to /Applications..."
	sudo rm -rf /Applications/SMCFanHelper.app
	sudo cp -R "$(PRODUCTS_DIR)/SMCFanHelper.app" /Applications/
	sudo chown -R root:wheel /Applications/SMCFanHelper.app
	@echo "Registering helper..."
	/Applications/SMCFanHelper.app/Contents/MacOS/SMCFanInstaller
	@echo "Verifying..."
	@sudo launchctl list | grep $(HELPER_BUNDLE_ID) && echo "Helper registered." || echo "Warning: helper not found in launchctl."

uninstall-helper:
	@echo "Uninstalling helper..."
	-sudo launchctl bootout system/$(HELPER_BUNDLE_ID) || true
	-sudo sfltool resetbtm || true
	-sudo rm -f /Library/LaunchDaemons/$(HELPER_BUNDLE_ID).plist
	-sudo rm -f /Library/PrivilegedHelperTools/$(HELPER_BUNDLE_ID)
	-sudo rm -rf /Applications/SMCFanHelper.app
	-sudo rm -f /etc/newsyslog.d/smcfan.conf
	-sudo rm -rf /Library/Logs/smcfan
	@echo "Helper uninstalled."

XCTEST = $(shell xcrun --find xctest)
TEST_BUNDLE = .build/arm64-apple-macosx/debug/SMCFanPackageTests.xctest

test-integration: build
	"$(SWIFT_MK_BIN)" toolchain swiftpm build -- --build-tests
	sudo $(XCTEST) -XCTest IntegrationTests $(TEST_BUNDLE)
