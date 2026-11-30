.PHONY: build run dev test clear-icon-cache

build:
	./build_app.sh

run:
	./build_app.sh --run

dev:
	./build_app.sh --dev --run

test:
	mkdir -p build/module-cache
	swiftc -module-cache-path build/module-cache -target "$$(uname -m)-apple-macosx14.0" src/models/*.swift src/services/*.swift tests/*.swift -o build/test_runner
	./build/test_runner

clear-icon-cache:
	@sh ./scripts/refresh-app-icon.sh build/MacCleanX.app build/MacCleanXDev.app
