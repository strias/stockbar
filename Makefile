build: stockbar config.yaml

# Build to a new file, then mv: macOS can refuse a binary that was written over while it runs.
stockbar: stockbar.swift
	swiftc -O stockbar.swift -o stockbar.new
	mv stockbar.new stockbar

config.yaml:
	cp config.example.yaml config.yaml

check: build
	./stockbar --check

run: build
	./stockbar

# Start now and at login. Run it again after each new build to restart the app.
install: build
	./stockbar --install

uninstall: build
	./stockbar --uninstall

# The release zip: one binary for Apple silicon and Intel, macOS 14 or later, with a starter config.
dist:
	rm -rf dist && mkdir -p dist/stockbar
	swiftc -O -target arm64-apple-macos14 stockbar.swift -o dist/arm64
	swiftc -O -target x86_64-apple-macos14 stockbar.swift -o dist/x86_64
	lipo -create dist/arm64 dist/x86_64 -output dist/stockbar/stockbar
	codesign --force --sign - dist/stockbar/stockbar
	rm dist/arm64 dist/x86_64
	cp config.example.yaml dist/stockbar/config.yaml
	cp LICENSE README.md dist/stockbar/
	cd dist && zip -qr stockbar-macos.zip stockbar

.PHONY: build check run install uninstall dist
