# Poor Richard
.PHONY: build test release app app-release zip install uninstall clean

FLAGS := -Xswiftc -file-prefix-map -Xswiftc "$(CURDIR)=."
NAME := Poor Richard.app
VERSION := $(shell /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' App/Info.plist)
ZIP := build/Poor-Richard-$(VERSION).zip

build:
	swift build

test:
	swift test

# Puts the bundle together. $(1) = debug, release, or universal, $(2) = the folder with the two programs
define assemble
	mkdir -p "build/$(1)/$(NAME)/Contents/MacOS"
	install -m 644 App/Info.plist "build/$(1)/$(NAME)/Contents/Info.plist"
	rm -rf "build/$(1)/$(NAME)/Contents/Resources"
	mkdir -p "build/$(1)/$(NAME)/Contents/Resources"
	cp -R Content CONTENT-LICENSES.md LICENSE "build/$(1)/$(NAME)/Contents/Resources/"
	xcrun actool App/AppIcon.icon --compile "build/$(1)/$(NAME)/Contents/Resources" --app-icon AppIcon --platform macosx \
		--minimum-deployment-target 26.0 --output-partial-info-plist "build/$(1)/icon.plist" --errors --output-format human-readable-text > /dev/null
	mkdir -p "build/$(1)/$(NAME)/Contents/Resources/Install"
	install -m 755 "$(2)/PoorRichard" "build/$(1)/$(NAME)/Contents/MacOS/PoorRichard"
	install -m 755 "$(2)/poorrichardd" scripts/install.sh scripts/uninstall.sh "build/$(1)/$(NAME)/Contents/Resources/Install/"
	install -m 644 App/agent.plist App/daemon.plist "build/$(1)/$(NAME)/Contents/Resources/Install/"
	touch "build/$(1)/$(NAME)"
endef

# A release build must not contain the DEBUG code. $(1) = release or universal
define check
	strip -Sx "build/$(1)/$(NAME)/Contents/MacOS/PoorRichard" "build/$(1)/$(NAME)/Contents/Resources/Install/poorrichardd"
	scripts/check-release.sh "build/$(1)/$(NAME)/Contents/MacOS/PoorRichard"
	scripts/check-release.sh "build/$(1)/$(NAME)/Contents/Resources/Install/poorrichardd"
endef

# The app for development, with the escape hatch and the fake clock.
app: build
	$(call assemble,debug,$$(swift build --show-bin-path))
	scripts/sign.sh "build/debug/$(NAME)/Contents/Resources/Install/poorrichardd"
	scripts/sign.sh "build/debug/$(NAME)"

release:
	swift build -c release $(FLAGS)
	$(call assemble,release,$$(swift build -c release --show-bin-path))
	$(call check,release)

app-release: release
	scripts/sign.sh "build/release/$(NAME)/Contents/Resources/Install/poorrichardd"
	scripts/sign.sh "build/release/$(NAME)"

# The download for a GitHub release: for Apple silicon and Intel, with an ad-hoc signature, so it contains no personal certificate.
UNIVERSAL := -c release --arch arm64 --arch x86_64
zip:
	swift build $(UNIVERSAL) $(FLAGS)
	$(call assemble,universal,$$(swift build $(UNIVERSAL) --show-bin-path))
	$(call check,universal)
	codesign --force --options runtime --sign - "build/universal/$(NAME)/Contents/Resources/Install/poorrichardd"
	codesign --force --options runtime --sign - "build/universal/$(NAME)"
	codesign --verify --strict "build/universal/$(NAME)"
	rm -f "$(ZIP)"
	ditto -c -k --norsrc --keepParent "build/universal/$(NAME)" "$(ZIP)"
	cd build && shasum -a 256 "$(notdir $(ZIP))" | tee "$(notdir $(ZIP)).sha256"

# Builds the release app and installs it with its root daemon. It asks for the administrator password.
install: app-release
	@test "$$(id -u)" != 0 || { echo "Run make install without sudo. It asks for the password itself."; exit 1; }
	sudo "build/release/$(NAME)/Contents/Resources/Install/install.sh" "$$(id -u)"

uninstall:
	sudo scripts/uninstall.sh

clean:
	rm -rf .build
