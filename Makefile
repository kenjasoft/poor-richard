# Poor Richard. `make install` comes with the daemon in Phase 4.
.PHONY: build test release app app-release dev-on dev-off clean

FLAGS := -Xswiftc -file-prefix-map -Xswiftc "$(CURDIR)=."
NAME := Poor Richard.app

build:
	swift build

test:
	swift test

# Puts the bundle together. $(1) = debug or release
define assemble
	mkdir -p "build/$(1)/$(NAME)/Contents/MacOS"
	install -m 644 App/Info.plist "build/$(1)/$(NAME)/Contents/Info.plist"
	install -m 755 "$$(swift build -c $(1) --show-bin-path)/PoorRichard" "build/$(1)/$(NAME)/Contents/MacOS/PoorRichard"
endef

# The app for development, with the escape hatch and the fake clock.
app: build
	$(call assemble,debug)
	scripts/sign.sh "build/debug/$(NAME)"

# A release build must not contain the DEBUG code.
release:
	swift build -c release $(FLAGS)
	$(call assemble,release)
	strip -Sx "build/release/$(NAME)/Contents/MacOS/PoorRichard"
	scripts/check-release.sh "build/release/$(NAME)/Contents/MacOS/PoorRichard"

app-release: release
	scripts/sign.sh "build/release/$(NAME)"

# Runs the DEBUG app at each login. This locks the Mac at night.
dev-on: app
	scripts/agent.sh on

dev-off:
	scripts/agent.sh off

clean:
	rm -rf .build
