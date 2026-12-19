LABEL  = local.stockbar
PLIST  = $(HOME)/Library/LaunchAgents/$(LABEL).plist
DOMAIN = gui/$(shell id -u)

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

# Start at login. Run it again after each new build to restart the app.
install: build
	mkdir -p $(dir $(PLIST))
	printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
	  '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
	  '<plist version="1.0"><dict>' \
	  '  <key>Label</key><string>$(LABEL)</string>' \
	  '  <key>ProgramArguments</key><array><string>$(CURDIR)/stockbar</string></array>' \
	  '  <key>RunAtLoad</key><true/>' \
	  '  <key>LimitLoadToSessionType</key><string>Aqua</string>' \
	  '</dict></plist>' > $(PLIST)
	plutil -lint $(PLIST)  # a folder name with & or < makes the file invalid
	-launchctl bootout $(DOMAIN)/$(LABEL) 2>/dev/null
	sleep 2
	launchctl bootstrap $(DOMAIN) $(PLIST)

uninstall:
	-launchctl bootout $(DOMAIN)/$(LABEL)
	rm -f $(PLIST)

.PHONY: build check run install uninstall
