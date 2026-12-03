CC = clang
ARCH = -arch arm64 -arch x86_64
VERSION ?= $(shell tr -d '[:space:]' < VERSION)
ifeq ($(VERSION),)
$(error no version: VERSION is missing or empty)
endif
CFLAGS = -fobjc-arc -O2 -mmacosx-version-min=12.0 -DSIXTY_VERSION=\"$(VERSION)\"
# make plugin DEBUG=1 builds the driver with its streaming diagnostics and its debug commands
PLUGIN_DEFS = $(if $(DEBUG),-DSIXTY_DEBUG=1)

all: plugin

plugin:
	$(CC) $(ARCH) -bundle $(CFLAGS) $(PLUGIN_DEFS) -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost plugin/SixtyDevice.m -o SixtyDevice
	tools/check-txlists.sh SixtyDevice

# the driver's isochronous transaction lists don't cross a memory page (the engine doc's bug catalogue);
# make plugin runs it too
check-txlists:
	tools/check-txlists.sh SixtyDevice

# captest: host-side checks of the capture path, no mixer needed (tools/tests/captest.m); both slices are
# built, and the one for this Mac runs
captest:
	$(CC) $(ARCH) $(CFLAGS) -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost tools/tests/captest.m -o tools/tests/captest
	tools/tests/captest

clean:
	rm -f SixtyDevice tools/tests/captest

.PHONY: all plugin check-txlists captest clean
