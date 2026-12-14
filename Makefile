APP := Kernest.app
SIGN := codesign --force --sign - --entitlements Resources/Kernest.entitlements
export CLANG_MODULE_CACHE_PATH := $(CURDIR)/.build/ModuleCache
export SWIFTPM_MODULECACHE_OVERRIDE := $(CLANG_MODULE_CACHE_PATH)

.PHONY: app cli run test smoke
app: cli
	swift build -c release --product Kernest
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp .build/release/Kernest .build/Kernest-new
	mv -f .build/Kernest-new $(APP)/Contents/MacOS/Kernest
	cp -R Resources/Distributions $(APP)/Contents/Resources/
	cp Resources/Info.plist $(APP)/Contents/
	swift Scripts/Icon.swift
	iconutil -c icns .build/Kernest.iconset -o $(APP)/Contents/Resources/Kernest.icns
	$(SIGN) $(APP)
	codesign --verify --strict $(APP)

cli:
	swift build -c release --product KernestCLI
	cp .build/release/KernestCLI .build/kernest-cli
	$(SIGN) .build/kernest-cli
	codesign --verify --strict .build/kernest-cli
	mv -f .build/kernest-cli kernest

run: app
	open $(APP)

test:
	swift test

smoke: cli
	swift build --product Smoke
	cp .build/debug/Smoke .build/SmokeSigned
	$(SIGN) .build/SmokeSigned
	.build/SmokeSigned "$(ISO)"
