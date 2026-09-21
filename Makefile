.PHONY: gen build run clean test sign lint

APP := Perch
BUILD_DIR := $(PWD)/build
APP_PATH := $(BUILD_DIR)/Build/Products/Debug/$(APP).app

gen:
	@xcodegen generate --quiet
	@echo "→ $(APP).xcodeproj üretildi"

build: gen
	@xcodebuild -project $(APP).xcodeproj -scheme $(APP) -configuration Debug \
		-derivedDataPath $(BUILD_DIR) build \
		CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
		| grep -E "error:|warning:|BUILD" || true

run: build
	@pkill -x $(APP) || true
	@open $(APP_PATH)

test: gen
	@xcodebuild -project $(APP).xcodeproj -scheme $(APP) -configuration Debug \
		-derivedDataPath $(BUILD_DIR) test \
		CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO

sign: build
	@./Scripts/sign-local.sh $(APP_PATH)

clean:
	@rm -rf $(BUILD_DIR) $(APP).xcodeproj
	@echo "→ temizlendi"
