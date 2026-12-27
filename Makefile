.PHONY: build release test network-test run app dmg design-shots icon clean

build:
	swift build

release:
	swift build -c release --product PacketLens

test:
	./scripts/run-tests.sh

network-test:
	PACKETLENS_NETWORK_TESTS=1 ./scripts/run-tests.sh --filter RealNetworkIntegrationTests

run:
	swift run PacketLens

app:
	./scripts/package-app.sh

dmg:
	./scripts/package-dmg.sh

design-shots:
	./scripts/generate-design-shots.sh

icon:
	./scripts/generate-app-icon.sh

clean:
	swift package clean
	rm -rf dist
