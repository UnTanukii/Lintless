.PHONY: build debug run test clean

build:
	./scripts/build-app.sh

debug:
	CONFIG=debug ./scripts/build-app.sh

run: build
	-pkill -x Lintless
	open build/Lintless.app

test:
	swift test

clean:
	rm -rf .build build
