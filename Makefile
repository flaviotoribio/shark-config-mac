# Shark Config: native macOS app for Attack Shark mice.
#
#   make          build the app into build/Shark Config.app
#   make run      build and open it
#   make demo     open it with sample data, no mouse needed
#   make simulate open it with a simulated mouse: CASE=no-reads, or pick one in the Simulate menu
#   make test     run the unit tests
#   make install  copy the app to /Applications
#   make release  build the two zips for a GitHub release into build/release
#   make icon     redraw Support/Icon/AppIcon.icns from AppIcon.svg
#   make clean

APP := build/Shark Config.app
# Universal: one build that runs on Apple silicon and Intel Macs
ARCHS := --arch arm64 --arch x86_64
BIN := .build/apple/Products/Release
VERSION := $(shell sed -n 's/.*current = "\(.*\)"/\1/p' Sources/SharkKit/Version.swift)
RELEASE := build/release

.PHONY: app run demo simulate test install release icon clean

app:
	swift build -c release $(ARCHS)
	rm -rf "$(APP)"
	mkdir -p "$(APP)/Contents/MacOS"
	mkdir -p "$(APP)/Contents/Resources"
	cp Support/Info.plist "$(APP)/Contents/Info.plist"
	cp Support/Icon/AppIcon.icns "$(APP)/Contents/Resources/AppIcon.icns"
	/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" "$(APP)/Contents/Info.plist"
	/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(VERSION)" "$(APP)/Contents/Info.plist"
	cp $(BIN)/SharkConfig "$(APP)/Contents/MacOS/SharkConfig"
	cp $(BIN)/sharkctl build/sharkctl
	cp $(BIN)/sharkctl "$(APP)/Contents/MacOS/sharkctl"
	codesign --force --sign - build/sharkctl
	codesign --force --sign - "$(APP)/Contents/MacOS/sharkctl"
	codesign --force --sign - "$(APP)"

run: app
	open "$(APP)"

demo: app
	open -n "$(APP)" --args --demo

simulate: app
	open -n "$(APP)" --args --simulate $(CASE)

test:
	swift test

install: app
	rm -rf "/Applications/Shark Config.app"
	cp -R "$(APP)" /Applications/

# Unsigned builds: macOS asks the user to allow the app on first open
release: test app
	mkdir -p $(RELEASE)
	ditto -c -k --keepParent "$(APP)" "$(RELEASE)/Shark-Config-$(VERSION).zip"
	cd build && zip -q -X "release/sharkctl-$(VERSION).zip" sharkctl
	cd $(RELEASE) && shasum -a 256 *-$(VERSION).zip > checksums.txt
	cat $(RELEASE)/checksums.txt

ICONSET := build/AppIcon.iconset

icon:
	mkdir -p $(ICONSET)
	for size in 16 32 128 256 512; do \
		swift Support/Icon/render.swift Support/Icon/AppIcon.svg $(ICONSET)/icon_$${size}x$${size}.png $$size; \
		swift Support/Icon/render.swift Support/Icon/AppIcon.svg $(ICONSET)/icon_$${size}x$${size}@2x.png $$((size * 2)); \
	done
	iconutil --convert icns --output Support/Icon/AppIcon.icns $(ICONSET)

clean:
	rm -rf .build build
