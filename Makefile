# Poor Richard. `make app` and `make install` come with the app in later phases.
.PHONY: build test release clean

build:
	swift build

test:
	swift test

# A release build must compile without the DEBUG-only code.
release:
	swift build -c release

clean:
	rm -rf .build
