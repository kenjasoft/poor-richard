# Phase 0 prototypes. SIGN=- gives an ad-hoc signature.
SIGN ?= -
APP := build/PRProbe.app
.PHONY: app clean
app:
	swift build -c release -debug-info-format none -Xswiftc -file-prefix-map -Xswiftc "$(CURDIR)=."
	rm -rf $(APP) && mkdir -p $(APP)/Contents/MacOS
	cp Info.plist $(APP)/Contents/
	cp "$$(swift build -c release --show-bin-path)/PRProbe" $(APP)/Contents/MacOS/
	cp "$$(swift build -c release --show-bin-path)/prprobed" build/
	strip -Sx $(APP)/Contents/MacOS/PRProbe build/prprobed
	codesign --force --sign "$(SIGN)" --identifier com.kenjasoft.poorrichard.probed build/prprobed
	codesign --force --sign "$(SIGN)" $(APP)
	codesign --verify --strict $(APP)
clean:
	rm -rf .build build
