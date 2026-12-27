# Poor Richard
.PHONY: build test release app app-release install uninstall clean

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
	rm -rf "build/$(1)/$(NAME)/Contents/Resources"
	mkdir -p "build/$(1)/$(NAME)/Contents/Resources"
	cp -R Content CONTENT-LICENSES.md LICENSE "build/$(1)/$(NAME)/Contents/Resources/"
	install -m 755 "$$(swift build -c $(1) --show-bin-path)/PoorRichard" "build/$(1)/$(NAME)/Contents/MacOS/PoorRichard"
	install -m 755 "$$(swift build -c $(1) --show-bin-path)/poorrichardd" "build/$(1)/poorrichardd"
endef

# The app for development, with the escape hatch and the fake clock.
app: build
	$(call assemble,debug)
	scripts/sign.sh "build/debug/$(NAME)"
	scripts/sign.sh build/debug/poorrichardd

# A release build must not contain the DEBUG code.
release:
	swift build -c release $(FLAGS)
	$(call assemble,release)
	strip -Sx "build/release/$(NAME)/Contents/MacOS/PoorRichard" build/release/poorrichardd
	scripts/check-release.sh "build/release/$(NAME)/Contents/MacOS/PoorRichard"
	scripts/check-release.sh build/release/poorrichardd

app-release: release
	scripts/sign.sh "build/release/$(NAME)"
	scripts/sign.sh build/release/poorrichardd

# Builds the release app and installs it with its root daemon. It asks for the administrator password.
install: app-release
	@test "$$(id -u)" != 0 || { echo "Run make install without sudo. It asks for the password itself."; exit 1; }
	sudo scripts/install.sh "$$(id -u)"

uninstall:
	sudo scripts/uninstall.sh

clean:
	rm -rf .build
