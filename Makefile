.PHONY: build run dev install dmg release release-minor release-major test clear-icon-cache

APP_NAME := MacZestKit
BUILD_APP := build/$(APP_NAME).app
INSTALLED_APP := /Applications/$(APP_NAME).app
LSREGISTER := /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

build:
	./build_app.sh

run:
	./build_app.sh --run

dev:
	./build_app.sh --dev --run

install: build
	@echo "Installing $(APP_NAME).app to /Applications..."
	@if pgrep -x "$(APP_NAME)" >/dev/null 2>&1; then \
		pkill -x "$(APP_NAME)" 2>/dev/null || true; \
		for _ in 1 2 3 4 5; do pgrep -x "$(APP_NAME)" >/dev/null 2>&1 || break; sleep 0.5; done; \
	fi
	@rm -rf "$(INSTALLED_APP)"
	@ditto "$(BUILD_APP)" "$(INSTALLED_APP)"
	@touch "$(INSTALLED_APP)"
	@$(LSREGISTER) -f "$(INSTALLED_APP)" 2>/dev/null || true
	@echo "Installed to $(INSTALLED_APP)"
	@echo "Launching $(INSTALLED_APP)..."
	@open "$(INSTALLED_APP)"

dmg:
	./scripts/build-dmg.sh

release:
	./scripts/release.sh $(if $(VERSION),$(VERSION),$(or $(BUMP),patch)) $(if $(filter 1 true yes,$(PUSH)),--push) $(if $(filter 1 true yes,$(DRY_RUN)),--dry-run)

release-minor:
	./scripts/release.sh minor $(if $(filter 1 true yes,$(PUSH)),--push) $(if $(filter 1 true yes,$(DRY_RUN)),--dry-run)

release-major:
	./scripts/release.sh major $(if $(filter 1 true yes,$(PUSH)),--push) $(if $(filter 1 true yes,$(DRY_RUN)),--dry-run)

test:
	mkdir -p build/module-cache
	swiftc -module-cache-path build/module-cache -target "$$(uname -m)-apple-macosx14.0" src/models/*.swift src/services/*.swift tests/*.swift -o build/test_runner
	./build/test_runner

clear-icon-cache:
	@sh ./scripts/refresh-app-icon.sh build/MacZestKit.app build/MacZestKitDev.app "$(INSTALLED_APP)"
