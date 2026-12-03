.PHONY: dev ui-install ui-build engine-dev test build build-all clean

APP_NAME := proxycore
DIST_DIR := dist
ENGINE_DIR := engine
UI_DIR := ui
IOS_DIR := mobile-sdk/ios/ProxyCoreKit
ANDROID_DIR := mobile-sdk/android

ui-install:
	cd $(UI_DIR) && npm install

ui-build:
	cd $(UI_DIR) && npm run build

dev:
	@echo "Starting ProxyCore Hub (:8081 / :8888) + Vite HMR (:5173)..."
	@trap 'kill 0' EXIT; \
	(cd $(ENGINE_DIR) && go run ./cmd/proxycore --no-browser) & \
	(cd $(UI_DIR) && npm run dev) & \
	wait

engine-dev:
	cd $(ENGINE_DIR) && go run ./cmd/proxycore

test:
	@echo "==> [1/4] UI typecheck, Vitest unit tests & production build..."
	cd $(UI_DIR) && npm run typecheck && npm test -- --run && npm run build
	@echo "==> [2/4] iOS ProxyCoreKit Swift 6 tests..."
	cd $(IOS_DIR) && swift test
	@echo "==> [3/4] Android proxycore-debug unit tests & proxycore-no-op release AAR..."
	cd $(ANDROID_DIR) && ./gradlew :proxycore-debug:testDebugUnitTest :proxycore-no-op:assembleRelease
	@if command -v go >/dev/null 2>&1; then \
		echo "==> [4/4] Go Desktop Hub unit tests..."; \
		cd $(ENGINE_DIR) && go mod tidy && go test -v ./...; \
	else \
		echo "==> [4/4 SKIP] Go toolchain not installed locally"; \
	fi

build: ui-build
	mkdir -p $(DIST_DIR)
	cd $(ENGINE_DIR) && go mod tidy && CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o ../$(DIST_DIR)/$(APP_NAME) ./cmd/proxycore

build-all: ui-build
	mkdir -p $(DIST_DIR)
	cd $(ENGINE_DIR) && go mod tidy
	@echo "==> Building darwin/arm64..."
	cd $(ENGINE_DIR) && CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -ldflags="-s -w" -o ../$(DIST_DIR)/$(APP_NAME)-darwin-arm64 ./cmd/proxycore
	@echo "==> Building darwin/amd64..."
	cd $(ENGINE_DIR) && CGO_ENABLED=0 GOOS=darwin GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o ../$(DIST_DIR)/$(APP_NAME)-darwin-amd64 ./cmd/proxycore
	@echo "==> Building windows/amd64..."
	cd $(ENGINE_DIR) && CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o ../$(DIST_DIR)/$(APP_NAME)-windows-amd64.exe ./cmd/proxycore
	@echo "==> Artifacts ready in $(DIST_DIR)/"
	ls -lh $(DIST_DIR)

clean:
	rm -rf $(DIST_DIR)
	rm -rf $(UI_DIR)/node_modules
	rm -rf $(ENGINE_DIR)/internal/webui/dist/*
	touch $(ENGINE_DIR)/internal/webui/dist/.gitkeep

MACOS_DIR := desktop/macos
MACOS_PROJECT := $(MACOS_DIR)/ProxyCoreMac.xcodeproj

.PHONY: mac-engine mac-build-testflight mac-build-direct mac-dmg

mac-engine:
	./$(MACOS_DIR)/scripts/build_engine_universal.sh

mac-build-testflight: mac-engine
	xcodebuild -project $(MACOS_PROJECT) \
		-scheme ProxyCoreMac-TestFlight \
		-configuration Release \
		-derivedDataPath $(DIST_DIR)/macos-testflight \
		build

mac-build-direct: mac-engine
	xcodebuild -project $(MACOS_PROJECT) \
		-scheme ProxyCoreMac-Direct \
		-configuration DirectRelease \
		-derivedDataPath $(DIST_DIR)/macos-direct \
		build

mac-dmg: mac-build-direct
	./$(MACOS_DIR)/scripts/package_direct_dmg.sh \
		$(DIST_DIR)/macos-direct/Build/Products/DirectRelease/ProxyCore.app \
		$(DIST_DIR)/ProxyCore-Direct.dmg
