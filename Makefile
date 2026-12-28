# FrameLit — native macOS build using the installed Xcode toolchain.
APP_NAME := FrameLit
BUILD_DIR ?= build
SRC_DIR := src/FrameLit
APP_BUNDLE := $(BUILD_DIR)/$(APP_NAME).app
CONTENTS := $(APP_BUNDLE)/Contents
RESOURCES_DIR := $(CONTENTS)/Resources
HELPER_BUNDLE := $(CONTENTS)/Library/LoginItems/FrameLitLauncher.app
SDK := $(shell xcrun --sdk macosx --show-sdk-path)
SWIFTC := xcrun swiftc
TARGET ?= arm64-apple-macos26.0
SOURCES := $(shell find $(SRC_DIR) -name '*.swift' | sort)
FRAMEWORKS := -framework AppKit -framework ApplicationServices -framework Carbon -framework ServiceManagement -framework Combine -framework SwiftUI
SWIFT_FLAGS := -sdk $(SDK) -target $(TARGET) -swift-version 5 -O -module-name FrameLit $(FRAMEWORKS)
TEST_BUNDLE := $(BUILD_DIR)/FrameLitTests.app
UI_TEST_BUNDLE := $(BUILD_DIR)/FrameLitUITests.app
INTERACTION_TEST_BUNDLE := $(BUILD_DIR)/FrameLitInteractionTests.app
GRID_EDITOR_TEST_BUNDLE := $(BUILD_DIR)/FrameLitGridEditorTests.app
LOCALIZATION_TEST_BUNDLE := $(BUILD_DIR)/FrameLitLocalizationTests.app
TEST_DIR ?= tests/FrameLitTests

.PHONY: all build resources sign sign-adhoc run test test-model test-core test-localization test-ui test-interaction test-grid-editor test-precision test-hover test-diagnostics check check-strings check-assets check-docs clean bundle-id
all: sign

build: $(CONTENTS)/MacOS/$(APP_NAME) $(HELPER_BUNDLE)/Contents/MacOS/FrameLitLauncher

$(CONTENTS)/MacOS/$(APP_NAME): $(SOURCES) Makefile
	@mkdir -p $(CONTENTS)/MacOS
	@touch $(BUILD_DIR)/.metadata_never_index
	$(SWIFTC) $(SWIFT_FLAGS) -o $@ $(SOURCES)
	printf 'APPL????' > $(CONTENTS)/PkgInfo

$(HELPER_BUNDLE)/Contents/MacOS/FrameLitLauncher: src/FrameLitLauncher/main.swift src/FrameLitLauncher/Info.plist Makefile
	@mkdir -p $(HELPER_BUNDLE)/Contents/MacOS
	$(SWIFTC) -sdk $(SDK) -target $(TARGET) -swift-version 5 -O -framework AppKit -framework Foundation -o $@ src/FrameLitLauncher/main.swift
	cp src/FrameLitLauncher/Info.plist $(HELPER_BUNDLE)/Contents/Info.plist
	printf 'APPL????' > $(HELPER_BUNDLE)/Contents/PkgInfo

resources: build
	@mkdir -p $(RESOURCES_DIR)
	cp $(SRC_DIR)/Resources/Info.plist $(CONTENTS)/Info.plist
	cp $(SRC_DIR)/Resources/HorizontalCommands.json $(SRC_DIR)/Resources/VerticalCommands.json $(SRC_DIR)/Resources/Properties.plist $(SRC_DIR)/Resources/Foggle.plist $(SRC_DIR)/Resources/AppIcon.icns $(RESOURCES_DIR)/
	@for lproj in $(SRC_DIR)/Resources/*.lproj; do \
		[ -d "$$lproj" ] || continue; \
		locale=$${lproj##*/}; \
		mkdir -p "$(RESOURCES_DIR)/$$locale"; \
		cp "$$lproj/Localization.strings" "$(RESOURCES_DIR)/$$locale/"; \
	done
	xcrun actool $(SRC_DIR)/Resources/Assets.xcassets --compile $(RESOURCES_DIR) --platform macosx --minimum-deployment-target 26.0 --app-icon AppIcon --output-partial-info-plist $(BUILD_DIR)/asset-info.plist

# SIGNING_IDENTITY may be an exact SHA-1 fingerprint or exact identity name.
# The signer rejects missing/ambiguous identities and always enforces Team ZNSTKHPLY3.
export SIGNING_IDENTITY
sign: resources
	python3 tools/sign_app.py --helper "$(HELPER_BUNDLE)" --app "$(APP_BUNDLE)"

# Explicit one-off test only: ad hoc signing changes the designated requirement and
# breaks TCC permission continuity, so Accessibility approval may be needed again.
sign-adhoc: resources
	@echo 'WARNING: one-off ad hoc test signing changes the designated requirement and breaks TCC permission continuity.'
	codesign --force --sign - --timestamp=none "$(HELPER_BUNDLE)"
	codesign --force --sign - --timestamp=none "$(APP_BUNDLE)"
	codesign --verify --deep --strict "$(APP_BUNDLE)"

run: sign
	open $(APP_BUNDLE)

bundle-id:
	@/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' $(SRC_DIR)/Resources/Info.plist

test: test-model test-core test-localization test-ui test-interaction test-grid-editor test-precision test-hover test-diagnostics test-command-actions test-runtime-functionality test-support-functionality test-tiling-policy

test-model:
	@mkdir -p $(TEST_BUNDLE)/Contents/MacOS $(TEST_BUNDLE)/Contents/Resources/en.lproj
	@touch $(BUILD_DIR)/.metadata_never_index
	cp $(SRC_DIR)/Resources/HorizontalCommands.json $(SRC_DIR)/Resources/VerticalCommands.json $(SRC_DIR)/Resources/Properties.plist $(SRC_DIR)/Resources/Foggle.plist $(TEST_BUNDLE)/Contents/Resources/
	cp $(SRC_DIR)/Resources/en.lproj/Localization.strings $(TEST_BUNDLE)/Contents/Resources/en.lproj/
	$(SWIFTC) -sdk $(SDK) -target $(TARGET) -swift-version 5 -module-name FrameLitTests -o $(TEST_BUNDLE)/Contents/MacOS/FrameLitTests $(TEST_DIR)/*.swift $(filter-out $(SRC_DIR)/App/main.swift,$(SOURCES)) $(FRAMEWORKS)
	$(TEST_BUNDLE)/Contents/MacOS/FrameLitTests

test-core:
	@mkdir -p $(BUILD_DIR)
	$(SWIFTC) -sdk $(SDK) -target $(TARGET) -swift-version 5 -module-name FrameLitCoreTests -o $(BUILD_DIR)/FrameLitCoreTests tests/CoreRegression.swift $(filter-out $(SRC_DIR)/App/main.swift,$(SOURCES)) $(FRAMEWORKS)
	$(BUILD_DIR)/FrameLitCoreTests

test-localization: resources
	@mkdir -p $(LOCALIZATION_TEST_BUNDLE)/Contents/MacOS
	cp $(CONTENTS)/Info.plist $(LOCALIZATION_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.xxkingstuggle.FrameLit.LocalizationTests' $(LOCALIZATION_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable FrameLitLocalizationTests' $(LOCALIZATION_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleName FrameLitLocalizationTests' $(LOCALIZATION_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :LSBackgroundOnly true' $(LOCALIZATION_TEST_BUNDLE)/Contents/Info.plist 2>/dev/null || /usr/libexec/PlistBuddy -c 'Add :LSBackgroundOnly bool true' $(LOCALIZATION_TEST_BUNDLE)/Contents/Info.plist
	@mkdir -p $(LOCALIZATION_TEST_BUNDLE)/Contents/Resources
	cp -R $(CONTENTS)/Resources/*.lproj $(LOCALIZATION_TEST_BUNDLE)/Contents/Resources/
	$(SWIFTC) -sdk $(SDK) -target $(TARGET) -swift-version 5 -module-name FrameLitLocalizationTests -o $(LOCALIZATION_TEST_BUNDLE)/Contents/MacOS/FrameLitLocalizationTests tests/LocalizationRegression.swift $(SRC_DIR)/Support/Localization.swift -framework Foundation
	$(LOCALIZATION_TEST_BUNDLE)/Contents/MacOS/FrameLitLocalizationTests $(APP_BUNDLE)

test-ui: resources
	@mkdir -p $(UI_TEST_BUNDLE)/Contents/MacOS $(UI_TEST_BUNDLE)/Contents/Resources
	cp $(CONTENTS)/Info.plist $(UI_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.xxkingstuggle.FrameLit.UITests' $(UI_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable FrameLitUITests' $(UI_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleName FrameLitUITests' $(UI_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :LSBackgroundOnly true' $(UI_TEST_BUNDLE)/Contents/Info.plist 2>/dev/null || /usr/libexec/PlistBuddy -c 'Add :LSBackgroundOnly bool true' $(UI_TEST_BUNDLE)/Contents/Info.plist
	cp $(RESOURCES_DIR)/*.json $(RESOURCES_DIR)/*.plist $(RESOURCES_DIR)/Assets.car $(UI_TEST_BUNDLE)/Contents/Resources/
	cp -R $(RESOURCES_DIR)/*.lproj $(UI_TEST_BUNDLE)/Contents/Resources/
	$(SWIFTC) -sdk $(SDK) -target $(TARGET) -swift-version 5 -module-name FrameLitUITests -o $(UI_TEST_BUNDLE)/Contents/MacOS/FrameLitUITests tests/SettingsUIRegression.swift $(filter-out $(SRC_DIR)/App/main.swift,$(SOURCES)) $(FRAMEWORKS)
	BUILD_DIR="$(BUILD_DIR)" $(UI_TEST_BUNDLE)/Contents/MacOS/FrameLitUITests

test-interaction: resources
	@mkdir -p $(INTERACTION_TEST_BUNDLE)/Contents/MacOS $(INTERACTION_TEST_BUNDLE)/Contents/Resources
	cp $(CONTENTS)/Info.plist $(INTERACTION_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.xxkingstuggle.FrameLit.InteractionTests' $(INTERACTION_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable FrameLitInteractionTests' $(INTERACTION_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleName FrameLitInteractionTests' $(INTERACTION_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :LSBackgroundOnly true' $(INTERACTION_TEST_BUNDLE)/Contents/Info.plist 2>/dev/null || /usr/libexec/PlistBuddy -c 'Add :LSBackgroundOnly bool true' $(INTERACTION_TEST_BUNDLE)/Contents/Info.plist
	cp $(RESOURCES_DIR)/*.json $(RESOURCES_DIR)/*.plist $(INTERACTION_TEST_BUNDLE)/Contents/Resources/
	cp -R $(RESOURCES_DIR)/*.lproj $(INTERACTION_TEST_BUNDLE)/Contents/Resources/
	$(SWIFTC) -sdk $(SDK) -target $(TARGET) -swift-version 5 -O -module-name FrameLitInteractionTests -o $(INTERACTION_TEST_BUNDLE)/Contents/MacOS/FrameLitInteractionTests tests/InteractionRegression.swift $(filter-out $(SRC_DIR)/App/main.swift,$(SOURCES)) $(FRAMEWORKS)
	$(INTERACTION_TEST_BUNDLE)/Contents/MacOS/FrameLitInteractionTests

# Drives the real AreaGridView / CommandEditorView with local AppKit events in an isolated window and a temporary
# preference domain. GRID_EDITOR_ARTIFACTS (default $(BUILD_DIR)/grid-editor-shots) receives the light/dark PNG renders.
GRID_EDITOR_ARTIFACTS ?= $(BUILD_DIR)/grid-editor-shots
test-grid-editor: resources
	@mkdir -p $(GRID_EDITOR_TEST_BUNDLE)/Contents/MacOS $(GRID_EDITOR_TEST_BUNDLE)/Contents/Resources $(GRID_EDITOR_ARTIFACTS)
	cp $(CONTENTS)/Info.plist $(GRID_EDITOR_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.xxkingstuggle.FrameLit.GridEditorTests' $(GRID_EDITOR_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable FrameLitGridEditorTests' $(GRID_EDITOR_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleName FrameLitGridEditorTests' $(GRID_EDITOR_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :LSBackgroundOnly true' $(GRID_EDITOR_TEST_BUNDLE)/Contents/Info.plist 2>/dev/null || /usr/libexec/PlistBuddy -c 'Add :LSBackgroundOnly bool true' $(GRID_EDITOR_TEST_BUNDLE)/Contents/Info.plist
	cp $(RESOURCES_DIR)/*.json $(RESOURCES_DIR)/*.plist $(GRID_EDITOR_TEST_BUNDLE)/Contents/Resources/
	cp -R $(RESOURCES_DIR)/*.lproj $(GRID_EDITOR_TEST_BUNDLE)/Contents/Resources/
	$(SWIFTC) -sdk $(SDK) -target $(TARGET) -swift-version 5 -O -module-name FrameLitGridEditorTests -o $(GRID_EDITOR_TEST_BUNDLE)/Contents/MacOS/FrameLitGridEditorTests tests/GridEditorRegression.swift $(filter-out $(SRC_DIR)/App/main.swift,$(SOURCES)) $(FRAMEWORKS)
	BUILD_DIR="$(BUILD_DIR)" GRID_EDITOR_ARTIFACTS="$(GRID_EDITOR_ARTIFACTS)" $(GRID_EDITOR_TEST_BUNDLE)/Contents/MacOS/FrameLitGridEditorTests

# Reopens real views in separate processes and uses a disposable preference domain.
# Exercises versioned grid JSON, all coordinate consumers, and real resizable test windows.
PRECISION_TEST_BUNDLE := $(BUILD_DIR)/FrameLitPrecisionTests.app
test-precision: resources
	@mkdir -p $(PRECISION_TEST_BUNDLE)/Contents/MacOS $(PRECISION_TEST_BUNDLE)/Contents/Resources
	cp $(CONTENTS)/Info.plist $(PRECISION_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.xxkingstuggle.FrameLit.PrecisionTests' $(PRECISION_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable FrameLitPrecisionTests' $(PRECISION_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleName FrameLitPrecisionTests' $(PRECISION_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :LSBackgroundOnly true' $(PRECISION_TEST_BUNDLE)/Contents/Info.plist 2>/dev/null || /usr/libexec/PlistBuddy -c 'Add :LSBackgroundOnly bool true' $(PRECISION_TEST_BUNDLE)/Contents/Info.plist
	cp $(RESOURCES_DIR)/*.json $(RESOURCES_DIR)/*.plist $(PRECISION_TEST_BUNDLE)/Contents/Resources/
	cp -R $(RESOURCES_DIR)/*.lproj $(PRECISION_TEST_BUNDLE)/Contents/Resources/
	$(SWIFTC) -sdk $(SDK) -target $(TARGET) -swift-version 5 -module-name FrameLitPrecisionTests -o $(PRECISION_TEST_BUNDLE)/Contents/MacOS/FrameLitPrecisionTests tests/PrecisionRegression.swift $(filter-out $(SRC_DIR)/App/main.swift,$(SOURCES)) $(FRAMEWORKS)
	$(PRECISION_TEST_BUNDLE)/Contents/MacOS/FrameLitPrecisionTests

# Runs the real MenuItemView hover path in a child process so a crash is reported as a failure.
test-hover:
	@mkdir -p $(BUILD_DIR)
	$(SWIFTC) -sdk $(SDK) -target $(TARGET) -swift-version 5 -O -module-name FrameLitHoverTests -o $(BUILD_DIR)/FrameLitHoverTests tests/HoverRegression.swift $(filter-out $(SRC_DIR)/App/main.swift,$(SOURCES)) $(FRAMEWORKS)
	$(BUILD_DIR)/FrameLitHoverTests

# Logger tests use temporary directories only; the call-site privacy scan reads src/FrameLit from the repo root.
test-diagnostics:
	@mkdir -p $(BUILD_DIR)
	$(SWIFTC) -sdk $(SDK) -target $(TARGET) -swift-version 5 -O -module-name FrameLitDiagnosticTests -o $(BUILD_DIR)/FrameLitDiagnosticTests tests/DiagnosticLogRegression.swift $(SRC_DIR)/Support/DiagnosticLog.swift -framework Foundation -framework ApplicationServices
	$(BUILD_DIR)/FrameLitDiagnosticTests

.PHONY: test-command-actions test-runtime-functionality test-support-functionality test-tiling-policy
test-command-actions: FUNCTIONAL_SUITE = CommandActions
test-runtime-functionality: FUNCTIONAL_SUITE = RuntimeFunctionality
test-support-functionality: FUNCTIONAL_SUITE = SupportFunctionality
test-tiling-policy: FUNCTIONAL_SUITE = TilingPolicy
FUNCTIONAL_TEST_BUNDLE = $(BUILD_DIR)/$(APP_NAME)$(FUNCTIONAL_SUITE)Tests.app

# Real controls and model operations in test-only bundles and disposable stores.
test-command-actions test-runtime-functionality test-support-functionality test-tiling-policy: resources
	@mkdir -p $(FUNCTIONAL_TEST_BUNDLE)/Contents/MacOS $(FUNCTIONAL_TEST_BUNDLE)/Contents/Resources
	cp $(CONTENTS)/Info.plist $(FUNCTIONAL_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.xxkingstuggle.$(APP_NAME).$(FUNCTIONAL_SUITE)Tests' $(FUNCTIONAL_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable $(APP_NAME)$(FUNCTIONAL_SUITE)Tests' $(FUNCTIONAL_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :CFBundleName $(APP_NAME)$(FUNCTIONAL_SUITE)Tests' $(FUNCTIONAL_TEST_BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c 'Set :LSBackgroundOnly true' $(FUNCTIONAL_TEST_BUNDLE)/Contents/Info.plist 2>/dev/null || /usr/libexec/PlistBuddy -c 'Add :LSBackgroundOnly bool true' $(FUNCTIONAL_TEST_BUNDLE)/Contents/Info.plist
	cp $(RESOURCES_DIR)/*.json $(RESOURCES_DIR)/*.plist $(RESOURCES_DIR)/Assets.car $(FUNCTIONAL_TEST_BUNDLE)/Contents/Resources/
	cp -R $(RESOURCES_DIR)/*.lproj $(FUNCTIONAL_TEST_BUNDLE)/Contents/Resources/
	$(SWIFTC) -sdk $(SDK) -target $(TARGET) -swift-version 5 -O -module-name $(APP_NAME)$(FUNCTIONAL_SUITE)Tests -o $(FUNCTIONAL_TEST_BUNDLE)/Contents/MacOS/$(APP_NAME)$(FUNCTIONAL_SUITE)Tests tests/$(FUNCTIONAL_SUITE)Regression.swift $(filter-out $(SRC_DIR)/App/main.swift,$(SOURCES)) $(FRAMEWORKS)
	BUILD_DIR="$(BUILD_DIR)" $(FUNCTIONAL_TEST_BUNDLE)/Contents/MacOS/$(APP_NAME)$(FUNCTIONAL_SUITE)Tests

check-strings:
	@tools/check_localization.py
check-assets:
	@tools/check_assets.py
check-docs:
	@tools/check_docs.py
check: check-strings check-assets check-docs test

clean:
	rm -rf $(BUILD_DIR)
