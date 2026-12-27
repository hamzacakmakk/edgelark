.PHONY: gen build run clean test sign lint

APP := Edgelark
BUILD_DIR := $(PWD)/build
APP_PATH := $(BUILD_DIR)/Build/Products/Debug/$(APP).app

gen:
	@xcodegen generate --quiet
	@echo "→ $(APP).xcodeproj üretildi"

build: gen
	@mkdir -p $(BUILD_DIR)
	@if xcodebuild -project $(APP).xcodeproj -scheme $(APP) -configuration Debug \
		-derivedDataPath $(BUILD_DIR) build > $(BUILD_DIR)/build.log 2>&1; then \
		grep -E "warning:|BUILD SUCCEEDED" $(BUILD_DIR)/build.log | grep -v appintents; \
	else \
		grep -E "error:|BUILD FAILED" $(BUILD_DIR)/build.log; exit 1; \
	fi

# Uygulama sabit bir yoldan çalışır: macOS Erişilebilirlik iznini imza + yol ile
# eşler; build klasöründen açmak her derlemede izni bozabiliyordu.
INSTALL_PATH := $(HOME)/Applications/$(APP)\ Dev.app

run: build
	@pkill -x $(APP) || true
	@for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -x $(APP) >/dev/null || break; sleep 0.2; done
	@mkdir -p $(HOME)/Applications
	@rm -rf $(INSTALL_PATH)
	@ditto $(APP_PATH) $(INSTALL_PATH)
	@open $(INSTALL_PATH)
	@echo "→ $(INSTALL_PATH) başlatıldı"

test: gen
	@mkdir -p $(BUILD_DIR)
	@if xcodebuild -project $(APP).xcodeproj -scheme $(APP) -configuration Debug \
		-derivedDataPath $(BUILD_DIR) test > $(BUILD_DIR)/test.log 2>&1; then \
		grep -E "Test run with|Executed [0-9]+ tests, with|TEST SUCCEEDED" $(BUILD_DIR)/test.log | sort -u | tail -3; \
	else \
		grep -E "error:|failed \(|✘|TEST FAILED" $(BUILD_DIR)/test.log | head -20; exit 1; \
	fi

sign: build
	@./Scripts/sign-local.sh $(APP_PATH)

clean:
	@rm -rf $(BUILD_DIR) $(APP).xcodeproj
	@echo "→ temizlendi"

# --- Dağıtım (docs/RELEASE.md) ---------------------------------------------
# Hepsi DRY_RUN=1 ile kuru çalışır: `DRY_RUN=1 make release`
.PHONY: build-release notarize dmg appcast release

build-release:
	@./Scripts/build-release.sh

notarize:
	@./Scripts/notarize.sh dist/$(APP).app

dmg:
	@./Scripts/make-dmg.sh

appcast:
	@./Scripts/make-appcast.sh

release:
	@./Scripts/release.sh

# Uçtan uca kenar testi (Scripts/edge-harness.swift). İmleci kendisi sürer;
# koşarken fareye dokunma. Edgelark Dev'in Erişilebilirlik izni gerekir.
EDGE_OUT := $(BUILD_DIR)/edge-test.txt
.PHONY: edge-test
edge-test: build
	@swiftc -O Scripts/edge-harness.swift -o $(BUILD_DIR)/edge-harness
	@pkill -x $(APP) || true
	@for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -x $(APP) >/dev/null || break; sleep 0.2; done
	@rm -rf $(INSTALL_PATH) $(EDGE_OUT)
	@ditto $(APP_PATH) $(INSTALL_PATH)
	@open --env EDGELARK_EDGE_HARNESS=$(BUILD_DIR)/edge-harness --env EDGELARK_EDGE_HARNESS_OUT=$(EDGE_OUT) $(INSTALL_PATH)
	@echo "→ kenar testi koşuyor, fareye dokunma…"
	@sleep 4; while pgrep -f $(BUILD_DIR)/edge-harness >/dev/null; do sleep 1; done
	@cat $(EDGE_OUT)
	@grep -q "ÖZET: 0 hata" $(EDGE_OUT)
