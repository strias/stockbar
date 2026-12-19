APP = stockbar.app
BIN = $(APP)/Contents/MacOS/stockbar

build: $(APP)

# Build to a new file, then mv: macOS can refuse a binary that was written over while it runs.
$(APP): stockbar.swift Info.plist
	swiftc -O stockbar.swift -o stockbar.new
	mkdir -p $(APP)/Contents/MacOS
	cp Info.plist $(APP)/Contents/Info.plist
	mv stockbar.new $(BIN)
	codesign --force --sign - $(APP)

check: build
	$(BIN) --check

run: build
	open $(APP)

# Open at login (the switch in the panel does the same), then start it. After a new build, run it again.
install: build
	-pkill -x stockbar
	$(BIN) --install
	open $(APP)

uninstall: build
	-pkill -x stockbar
	$(BIN) --uninstall

# The release files, stockbar.dmg, stockbar-macos.zip and their SHA256SUMS (upload all three): stockbar.app for Apple silicon and Intel, macOS 14 or later.
dist:
	rm -rf dist && mkdir -p dist/stockbar.app/Contents/MacOS
	swiftc -O -target arm64-apple-macos14 stockbar.swift -o dist/arm64
	swiftc -O -target x86_64-apple-macos14 stockbar.swift -o dist/x86_64
	lipo -create dist/arm64 dist/x86_64 -output dist/stockbar.app/Contents/MacOS/stockbar
	rm dist/arm64 dist/x86_64
	cp Info.plist dist/stockbar.app/Contents/Info.plist
	codesign --force --sign - dist/stockbar.app
	cd dist && ditto -c -k --keepParent stockbar.app stockbar-macos.zip
	mkdir -p dist/dmg && cp -R dist/stockbar.app dist/dmg/ && ln -s /Applications dist/dmg/Applications
	hdiutil create -quiet -volname stockbar -srcfolder dist/dmg -fs HFS+ -format UDZO dist/stockbar.dmg
	rm -rf dist/dmg
	cd dist && shasum -a 256 stockbar.dmg stockbar-macos.zip > SHA256SUMS && cat SHA256SUMS

.PHONY: build check run install uninstall dist
