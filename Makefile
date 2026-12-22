APP = VeoStocks.app
BIN = $(APP)/Contents/MacOS/VeoStocks

build: $(APP)

# Build to a new file, then mv: macOS can refuse a binary that was written over while it runs.
$(APP): veostocks.swift Info.plist art/AppIcon.icns
	swiftc -O veostocks.swift -o veostocks.new
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp Info.plist $(APP)/Contents/Info.plist
	cp art/AppIcon.icns $(APP)/Contents/Resources/AppIcon.icns
	mv veostocks.new $(BIN)
	codesign --force --sign - $(APP)
	# A new date on the bundle: without it macOS can keep a placeholder for a changed icon.
	touch $(APP)

# The self-checks need no network. check-live also asks Yahoo, and reads your config.
check: build
	$(BIN) --check

check-live: build
	$(BIN) --check live

run: build
	open $(APP)

# Open at login (the switch in the panel does the same), then start it. After a new build, run it again.
install: build
	-pkill -x VeoStocks; pkill -x stockbar
	$(BIN) --install
	open $(APP)

uninstall: build
	-pkill -x VeoStocks; pkill -x stockbar
	$(BIN) --uninstall

# The release files, veostocks.dmg, veostocks-macos.zip and their SHA256SUMS (upload all three): VeoStocks.app for Apple silicon and Intel, macOS 14 or later.
# A release needs a "Developer ID Application" certificate in the keychain and notary
# credentials (the profile keeps the old name of the app) saved once with: xcrun notarytool store-credentials stockbar --team-id <team>
SIGN = $(shell security find-identity -v -p codesigning | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"')
NOTARY = stockbar

dist:
	@test -n "$(SIGN)" || { echo "No Developer ID Application certificate in the keychain"; exit 1; }
	rm -rf dist && mkdir -p dist/VeoStocks.app/Contents/MacOS
	swiftc -O -target arm64-apple-macos14 veostocks.swift -o dist/arm64
	swiftc -O -target x86_64-apple-macos14 veostocks.swift -o dist/x86_64
	lipo -create dist/arm64 dist/x86_64 -output dist/VeoStocks.app/Contents/MacOS/VeoStocks
	rm dist/arm64 dist/x86_64
	cp Info.plist dist/VeoStocks.app/Contents/Info.plist
	mkdir -p dist/VeoStocks.app/Contents/Resources && cp art/AppIcon.icns dist/VeoStocks.app/Contents/Resources/
	codesign --force --options runtime --timestamp --sign "$(SIGN)" dist/VeoStocks.app
	art/dmg.sh
	codesign --force --timestamp --sign "$(SIGN)" dist/veostocks.dmg
	# Apple checks the dmg and the app in it; the ticket is then stapled to both, so they open offline too.
	xcrun notarytool submit dist/veostocks.dmg --keychain-profile "$(NOTARY)" --wait
	xcrun stapler staple dist/veostocks.dmg
	xcrun stapler staple dist/VeoStocks.app
	spctl -a -vv -t install dist/veostocks.dmg
	cd dist && ditto -c -k --keepParent VeoStocks.app veostocks-macos.zip
	cd dist && shasum -a 256 veostocks.dmg veostocks-macos.zip > SHA256SUMS && cat SHA256SUMS

.PHONY: build check check-live run install uninstall dist
