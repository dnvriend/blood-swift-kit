# BloodSwiftKit — Zero-ObjC Swift/SwiftUI interop library & codegen for Blood 0.0.25
export PATH := $(HOME)/.blood/bin:$(HOME)/.local/bin:$(PATH)

APP_NAME     := BloodSwiftKit Demo
CLI_BIN      := bsk
PKG_PREFIX   := blood_swift_kit
INCLUDE_GUI  := yes
BLOOD_VER    := 0.0.25
PREFIX_BIN   ?= $(HOME)/.local/bin
SWIFT_TARGET := $(shell uname -m)-apple-macosx15.0

SWIFT_LIB_DIR  := pkg/blood_swift_kit/build
SWIFT_LIB      := $(SWIFT_LIB_DIR)/libBloodSwiftKit.a
SWIFT_MOD      := $(SWIFT_LIB_DIR)/BloodSwiftKit.swiftmodule
SWIFT_LIB_SRC  := $(wildcard swift/Sources/BloodSwiftKit/*.swift)

DEMO_SWIFT_DIR := apps/demo/build
DEMO_SWIFT_LIB := $(DEMO_SWIFT_DIR)/libBSKDemoViews.a
DEMO_SWIFT_SRC := $(wildcard apps/demo/src/ffi/*.swift)

.DEFAULT_GOAL := help

.PHONY: help pipeline doctor swift-lib swift-test demo-swift lock check lint quality test sanitize build dist dist-verify install uninstall reinstall security ai-map run-cli run-demo clean

pipeline: pipeline-banner-doctor doctor pipeline-banner-swift-lib swift-lib pipeline-banner-swift-test swift-test pipeline-banner-demo-swift demo-swift pipeline-banner-lock lock pipeline-banner-check check pipeline-banner-lint lint pipeline-banner-quality quality pipeline-banner-test test pipeline-banner-build build pipeline-banner-dist dist pipeline-banner-dist-verify dist-verify pipeline-banner-security security ## PRIMARY ENTRY POINT: doctor -> swift-lib -> swift-test -> demo-swift -> lock -> check -> lint -> quality -> test -> build -> dist -> dist-verify -> security (fail-fast)

.NOTPARALLEL: pipeline

pipeline-banner-%:
	@echo "==> pipeline: $*"

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

doctor: ## Verify Blood, Swift, clang, codesign, and bandage
	@command -v blood >/dev/null || { echo "ERROR: blood not found on PATH"; exit 1; }
	@blood --version | grep -q "$(BLOOD_VER)" || { echo "ERROR: expected blood $(BLOOD_VER), got: $$(blood --version)"; exit 1; }
	@command -v swiftc >/dev/null || { echo "ERROR: swiftc not found"; exit 1; }
	@command -v swift >/dev/null || { echo "ERROR: swift not found"; exit 1; }
	@command -v clang >/dev/null || { echo "ERROR: clang not found"; exit 1; }
	@command -v codesign >/dev/null || { echo "ERROR: codesign not found"; exit 1; }
	@command -v bandage >/dev/null || { echo "ERROR: bandage not found on PATH"; exit 1; }
	@blood --version
	@swiftc --version | head -n 1
	@bandage --version

swift-lib: $(SWIFT_LIB) ## Compile BloodSwiftKit Swift runtime static archive + .swiftmodule

$(SWIFT_LIB): $(SWIFT_LIB_SRC) Makefile
	@mkdir -p $(SWIFT_LIB_DIR)
	xcrun swiftc -parse-as-library -target $(SWIFT_TARGET) -O -emit-library -static \
		-module-name BloodSwiftKit \
		-emit-module -emit-module-path $(SWIFT_MOD) \
		$(SWIFT_LIB_SRC) -o $@

swift-test: ## Run SwiftPM unit tests for BloodSwiftKit
	cd swift && swift test

demo-swift: $(DEMO_SWIFT_LIB) ## Compile demo SwiftUI views against BloodSwiftKit.swiftmodule

$(DEMO_SWIFT_LIB): $(DEMO_SWIFT_SRC) $(SWIFT_LIB) Makefile
	@mkdir -p $(DEMO_SWIFT_DIR)
	xcrun swiftc -parse-as-library -target $(SWIFT_TARGET) -O -emit-library -static \
		-module-name BSKDemoViews \
		-I $(SWIFT_LIB_DIR) \
		$(DEMO_SWIFT_SRC) -o $@

check lint quality test sanitize ai-map build run-demo: swift-lib demo-swift

lock: ## Fetch and lock Blood package dependencies when needed
	@if [ ! -f package.lock ]; then blood pkg lock; fi

check: ## Typecheck, ownership check, and capability audit (all errors at once)
	blood check --all-errors --format=compact

lint: ## Soundness, style, and dead-code lints
	blood lint --dead

quality: ## Static architecture, dead-code, unused-dep, duplication & complexity gate (bandage)
	bandage

test: ## Run all Blood unit & mock-bridge tests with underflow/overflow guards
	blood test --guard

sanitize: ## Run tests under AddressSanitizer
	blood test --asan

build: ## Compile release bsk CLI and BloodSwiftKit Demo GUI
	@mkdir -p dist
	blood build $(PKG_PREFIX)_cli.main --release --opt 2 --lto thin -o dist/$(CLI_BIN)
ifeq ($(INCLUDE_GUI),yes)
	blood build $(PKG_PREFIX)_demo.main --release --opt 2 --lto thin -o dist/$(CLI_BIN)-demo
endif

dist: build ## Strip, sign, and package dist/$(CLI_BIN) and dist/$(APP_NAME).app
	./scripts/dist.sh "$(APP_NAME)" "$(CLI_BIN)" "$(INCLUDE_GUI)"

dist-verify: ## Verify codesign, zero Homebrew dylibs, binary size budget, and env -i smoke launch
	./scripts/dist-verify.sh "$(APP_NAME)" "$(CLI_BIN)" "$(INCLUDE_GUI)"

install: dist dist-verify ## Install signed bsk CLI to $(PREFIX_BIN)
	@mkdir -p "$(PREFIX_BIN)"
	install -m 0755 "dist/$(CLI_BIN)" "$(PREFIX_BIN)/$(CLI_BIN)"
	codesign --verify --strict "$(PREFIX_BIN)/$(CLI_BIN)"
	@echo "Installed CLI: $(PREFIX_BIN)/$(CLI_BIN) ($$($(PREFIX_BIN)/$(CLI_BIN) --version))"

uninstall: ## Remove installed bsk CLI from $(PREFIX_BIN)
	rm -f "$(PREFIX_BIN)/$(CLI_BIN)"
	@echo "Removed CLI: $(PREFIX_BIN)/$(CLI_BIN)"

reinstall: uninstall install ## Cleanly rebuild, verify, and reinstall bsk CLI

security: ## Ban unsafe outside ffi/, ban Objective-C files, and run gitleaks if installed
	./scripts/security-check.sh

ai-map: ## Single-call structural map + JSON diagnostics for AI agents
	blood map --sig --deps --smells
	blood check --all-errors --json

run-cli: ## Run bsk CLI in dev mode
	blood run $(PKG_PREFIX)_cli.main -- --version

run-demo: ## Launch native macOS SwiftUI demo app in dev mode
	blood run $(PKG_PREFIX)_demo.main

clean: ## Remove build artifacts and local Blood store cache
	rm -rf dist build target .blood $(SWIFT_LIB_DIR) $(DEMO_SWIFT_DIR) swift/.build
