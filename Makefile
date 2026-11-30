.PHONY: device-install device-resign test-quick test-all

device-install:
	@./Scripts/install_device.sh

device-resign:
	@SKIP_BUILD=1 ./Scripts/install_device.sh

test-quick:
	@./Scripts/run-unit-tests.sh --quick

test-all:
	@./Scripts/run-unit-tests.sh --all
