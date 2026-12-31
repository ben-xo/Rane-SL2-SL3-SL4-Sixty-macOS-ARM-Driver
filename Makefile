CC = clang
# CC_BOTH: clang for both architectures in one command. Apple's clang leaves four empty folders in TMPDIR each time it
# does that (none for one architecture), so here TMPDIR is build/tmp, which make clean removes with build/.
CC_BOTH = mkdir -p build/tmp && TMPDIR=build/tmp $(CC) -arch arm64 -arch x86_64
VERSION ?= $(shell tr -d '[:space:]' < VERSION)
ifeq ($(VERSION),)
$(error no version: VERSION is missing or empty)
endif
# the package's file and the run-through package's zip: the device's facts, in tools/device.sh
PKG_FILE := $(shell . tools/device.sh && echo "$$PKG_FILE")
ZIP_FILE_SIM := $(shell . tools/device.sh && echo "$$ZIP_FILE_SIM")
ifeq ($(PKG_FILE),)
$(error no package name: tools/device.sh is missing or sets no PKG_FILE)
endif
# -Werror=unguarded-availability: a call that Apple's headers mark as newer than macOS 12 stops the build. What they don't
# mark, check-macos-calls looks for in the built programs
OLDEST = -mmacosx-version-min=12.0 -Werror=unguarded-availability
# -Wall -Wextra -Werror: every warning stops the build, so one can't pass unread behind a PASS line (and the build is the
# same everywhere it is made). WARN is for what is built without CFLAGS; the test scripts that compile give the same.
# -Wno-unused-parameter: every parameter -Wextra finds unused is one a fixed signature gives: the HAL's plug-in
# interface, CoreAudio's listeners and IO procs, CoreMIDI's driver interface, IOKit's notifications, Foundation's
# blocks, Rane's Api functions, the engine's and the flasher's hooks, and the tests' stand-ins for system calls.
WARN = -Wall -Wextra -Wno-unused-parameter -Werror
CFLAGS = -fobjc-arc -O2 $(WARN) $(OLDEST) -DSIXTY_VERSION=\"$(VERSION)\"
# make plugin DEBUG=1 builds the driver with its streaming diagnostics, its debug commands and the simulated
# mixer (plugin/SixtySim.m, docs/SIMULATOR.md), which a release build has none of
PLUGIN_DEFS = $(if $(DEBUG),-DSIXTY_DEBUG=1 $(SIMDATA_INC))

all: plugin

# the simulated mixer's facts (tools/sim/simdata.json, docs/SIMULATOR.md) as a C header, for the debug
# driver's simulator, sixtysim and the test kit's simulation: no JSON is parsed at run time
SIMDATA_H = build/gen/SixtySimData.h
SIMDATA_INC = -Itools/sim -Ibuild/gen
$(SIMDATA_H): tools/sim/simdata.json tools/sim/gen-simdata.py
	@mkdir -p build/gen
	python3 -I tools/sim/gen-simdata.py tools/sim/simdata.json $@

# the results schema (tools/kit/results.schema.json) as a C string, for sixtysim's replay of a tester's results
# (tools/sim/replay.m), which checks a zip against it with no repository at hand
SCHEMA_H = build/gen/SixtyResultsSchema.h
$(SCHEMA_H): tools/kit/results.schema.json tools/sim/gen-schema.py
	@mkdir -p build/gen
	python3 -I tools/sim/gen-schema.py tools/kit/results.schema.json $@

# -fobjc-arc-exceptions: the driver catches exceptions from USB calls and carries on (usb_guard), so what the
# interrupted function held has to be released too, or a leaked interface would keep the mixer busy
plugin: $(if $(DEBUG),$(SIMDATA_H))
	$(CC_BOTH) -bundle $(CFLAGS) -fobjc-arc-exceptions $(PLUGIN_DEFS) -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost plugin/SixtyDevice.m -o SixtyDevice
	tools/check-kernel-buffers.sh SixtyDevice
	$(if $(DEBUG),,tools/check-macos-calls.sh SixtyDevice)

# every buffer the driver and sixtyflash hand to the kernel is page-safe: the transaction lists aligned in
# the built driver (check-txlists, the engine doc's bug catalogue), and no IO buffer made on the heap
# (AGENTS.md, "Platform lessons"); make plugin runs it too
check-kernel-buffers:
	tools/check-kernel-buffers.sh SixtyDevice

# the transaction lists' alignment alone (part of check-kernel-buffers)
check-txlists:
	tools/check-txlists.sh SixtyDevice

# macos-calls: the program that looks the calls up on a Mac with macOS 12, for tools/macos12-calls.txt; it builds for
# that Mac, and runs there (tools/macos-calls.m). The debug driver isn't checked: its simulated mixer is for maintainers
macos-calls:
	@mkdir -p build
	$(CC_BOTH) -fobjc-arc -O2 $(WARN) -mmacosx-version-min=12.0 -framework Foundation tools/macos-calls.m -o build/macos-calls

# captest: host-side checks of the capture path, no mixer needed (tools/test-capture.m); both slices are
# built, and the one for this Mac runs
captest:
	@mkdir -p build
	$(CC_BOTH) $(CFLAGS) -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost tools/test-capture.m -o build/test-capture
	build/test-capture

# reporttest: what the driver does with the reports the mixer sends, on a stand-in for its HID interface: one of a type it
# doesn't know is logged once a connection, and a late reply isn't taken for one; and the rate sends nothing and opens
# nothing (tools/test-reports.m, on the four drivers' tools/test-reports.inc.m)
reporttest:
	@mkdir -p build
	$(CC_BOTH) $(CFLAGS) -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost tools/test-reports.m -o build/test-reports
	build/test-reports

# faulttest: the driver against a stand-in mixer whose USB calls throw or are refused: no lock stays held, and the next stream starts; and
# its USB clock on macOS 12 to 15, from frame numbers (tools/test-usb-faults.m, on the four drivers'
# tools/test-faults.inc.m). Built twice, release and debug: the debug build also runs the cases for its test hooks, and
# the release build checks that it refuses them
faulttest: $(SIMDATA_H)
	@mkdir -p build
	$(CC_BOTH) $(CFLAGS) -fobjc-arc-exceptions -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost tools/test-usb-faults.m -o build/test-usb-faults
	build/test-usb-faults
	$(CC_BOTH) $(CFLAGS) -fobjc-arc-exceptions -DSIXTY_DEBUG=1 $(SIMDATA_INC) -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost tools/test-usb-faults.m -o build/test-usb-faults-debug
	build/test-usb-faults-debug

# miditest: host-side checks of the MIDI driver's byte handling, no mixer needed (tools/test-midi.c);
# both slices are built, and the one for this Mac runs
MIDI_CFLAGS = -O2 $(WARN) $(OLDEST) -Iplugin -Imidi
miditest:
	@mkdir -p build
	$(CC_BOTH) $(MIDI_CFLAGS) tools/test-midi.c -o build/test-midi
	build/test-midi

# the CoreMIDI driver plug-in (docs/SIXTY-MIDI.md): SixtyMidiDriver.plugin in the
# repository root, its version from VERSION, ad-hoc signed; then each slice must export the factory
MIDI_SRC = midi/SixtyMidiDriver.c midi/transport_hal.c midi/hidi.c midi/ump.c
midi:
	mkdir -p SixtyMidiDriver.plugin/Contents/MacOS
	$(CC_BOTH) -bundle $(MIDI_CFLAGS) -fvisibility=hidden -DSIXTY_VERSION=\"$(VERSION)\" $(MIDI_SRC) -framework CoreMIDI -framework CoreAudio -framework CoreFoundation -o SixtyMidiDriver.plugin/Contents/MacOS/SixtyMidiDriver
	cp midi/Info.plist SixtyMidiDriver.plugin/Contents/Info.plist
	plutil -replace CFBundleVersion -string "$(VERSION)" SixtyMidiDriver.plugin/Contents/Info.plist
	plutil -replace CFBundleShortVersionString -string "$(VERSION)" SixtyMidiDriver.plugin/Contents/Info.plist
	codesign --force --sign - SixtyMidiDriver.plugin
	@for a in arm64 x86_64; do nm -arch $$a -gU SixtyMidiDriver.plugin/Contents/MacOS/SixtyMidiDriver | grep -q ' _SixtyMidiDriver_Create$$' || { echo "midi: the $$a slice doesn't export SixtyMidiDriver_Create"; exit 1; }; done
	tools/check-macos-calls.sh SixtyMidiDriver.plugin/Contents/MacOS/SixtyMidiDriver
	@echo "midi: SixtyMidiDriver.plugin built ($$(lipo -archs SixtyMidiDriver.plugin/Contents/MacOS/SixtyMidiDriver | tr ' ' ','))"

# midipushtest: the mixer's MIDI from the engine's push to CoreMIDI, and its latency, with the engine, the
# transport and the driver's input path in one process and the HAL stubbed (tools/test-midi-push.m);
# both slices are built, and the one for this Mac runs
midipushtest:
	@mkdir -p build
	$(CC_BOTH) $(CFLAGS) -Iplugin -Imidi -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost -framework CoreMIDI tools/test-midi-push.m -o build/test-midi-push
	build/test-midi-push

# build the driver and install it into the installed driver bundle, then restart coreaudiod, which stops
# every audio device for a moment (tools/install-sixty.sh, which also takes --api and --midi; asks for
# administrator approval). The release package must be installed first. make install DEBUG=1 installs a debug
# build; make install puts a release build back.
install: plugin
	sudo tools/install-sixty.sh

# the Api frameworks Serato DJ Pro 2.5.5 loads (docs/SIXTY-AUDIO-ENGINE.md, section 8): tools/SixtyApi.m built once per
# mixer, each with Rane's install name, into the repository root as SixtyOneApi, SixtyTwoApi and
# SIXTY-EIGHTApi; each slice's exports are then checked against Rane's (tools/api-exports/)
API_TEST_FLAGS = $(CFLAGS) -framework Foundation -framework CoreAudio -framework IOKit -Iplugin
API_FLAGS = -dynamiclib $(CFLAGS) -fvisibility=hidden -current_version $(VERSION) -compatibility_version 1.0.0 -framework Foundation -framework CoreAudio -framework IOKit -Iplugin
api:
	$(CC_BOTH) $(API_FLAGS) -DSIXTY_API_MODEL=61 -install_name /Library/Frameworks/SixtyOneApi.framework/Versions/A/SixtyOneApi tools/SixtyApi.m -o SixtyOneApi
	$(CC_BOTH) $(API_FLAGS) -DSIXTY_API_MODEL=62 -install_name /Library/Frameworks/SixtyTwoApi.framework/Versions/A/SixtyTwoApi tools/SixtyApi.m -o SixtyTwoApi
	$(CC_BOTH) $(API_FLAGS) -DSIXTY_API_MODEL=68 -install_name /Library/Frameworks/SIXTY-EIGHTApi.framework/Versions/A/SIXTY-EIGHTApi tools/SixtyApi.m -o SIXTY-EIGHTApi
	tools/check-api-exports.sh SixtyOneApi tools/api-exports/SixtyOneApi.txt
	tools/check-api-exports.sh SixtyTwoApi tools/api-exports/SixtyTwoApi.txt
	tools/check-api-exports.sh SIXTY-EIGHTApi tools/api-exports/SIXTY-EIGHTApi.txt
	tools/check-macos-calls.sh SixtyOneApi SixtyTwoApi SIXTY-EIGHTApi

# sixtypanel: the mixer's status and settings from the command line (sixtypanel --help)
panel:
	$(CC_BOTH) $(CFLAGS) -framework Foundation -framework CoreAudio -framework IOKit -Itools -Iplugin tools/sixtypanel.m tools/SixtyPassthrough.m -o sixtypanel
	tools/check-macos-calls.sh sixtypanel

# paneltest: on the panel's own code with CoreAudio's calls replaced, so no mixer is needed: `sixtypanel stream` shows a
# NaN at an input wherever it is in a buffer, for every model's input pairs (tools/test-panel-peaks.m, on the stream test
# the four Rane drivers share), and each other command's output, exit status and what it writes to the driver, for every
# model (tools/test-panel-commands.m, on the running of cases the four share)
paneltest:
	@mkdir -p build
	$(CC_BOTH) $(CFLAGS) -framework Foundation -framework CoreAudio -framework IOKit -Iplugin -Itools tools/test-panel-peaks.m tools/SixtyPassthrough.m -o build/test-panel-peaks
	build/test-panel-peaks
	$(CC_BOTH) $(CFLAGS) -framework Foundation -framework CoreAudio -framework IOKit -Iplugin -Itools tools/test-panel-commands.m -o build/test-panel-commands
	build/test-panel-commands

dump:
	$(CC_BOTH) $(CFLAGS) -Itools -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost tools/sixtydump.m tools/SixtyPassthrough.m -o sixtydump
	tools/check-macos-calls.sh sixtydump

flash:
	$(CC_BOTH) $(CFLAGS) -Itools -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost tools/firmware/sixtyflash.m tools/SixtyPassthrough.m -o sixtyflash
	tools/check-macos-calls.sh sixtyflash

# the installer package and download zip, built into build/ (VERSION=x.y.z, default from VERSION); then
# the package's static checks (tools/check-package.sh: the payload against Installer/package/payload.txt,
# architectures, signatures, versions, Serato's kext version check, every script's syntax). Installs nothing.
# hosttests: every test that needs no mixer and is safe with one attached (the driver's code on stand-ins and on the host,
# the simulated mixer, the MIDI driver, the Api frameworks, the control panel, the kit, lifecycle.sh's run, the flasher's and
# the dump tool's arguments), each ending PASS or FAIL; factstest first, as the scripts the others test read tools/facts.sh. make
# package runs them first, so no package is built from a tree that fails one.
# flashstandintest refuses while a Rane device is attached: then it says so, and check-package's last line names it
# ("PASS (not run: ...)"), from build/hosttests-not-run.txt, which hosttests empties first.
hosttests: hosttests-begin factstest flashstandintest captest reporttest faulttest sixctest apisettest apicoretest miditest midipushtest kittest sixstest simtest mixtest flashargstest dumpargstest usbmatchtest controlpaneltest paneltest lifecycletest hwtesttest uidtest

hosttests-begin:
	@rm -f build/hosttests-not-run.txt

package: hosttests
	Installer/build-pkg.sh $(VERSION)
	tools/check-package.sh build/$(PKG_FILE) $(VERSION)

# format: lays out the Swift as .swift-format says, layout only (tools/format.sh); check-package's check 23 checks it.
format:
	tools/format.sh

# the debug run-through package (docs/SIMULATOR.md): the same payload with the debug driver, which has the
# simulated mixer, and sixtysim in /usr/local/bin; marked "DEBUG / SIMULATOR BUILD: not for testers"; into
# build/sim/, its zip named Rane-Sixty-DEBUG-SIMULATOR-not-for-testers.zip. Never published. Then
# check-package.sh --sim: the same checks, with the marking, the simulator in the driver only, and sixtysim.
# Installs nothing. It runs no host tests, so it empties build/hosttests-not-run.txt first (hosttests-begin): its last line
# names no test left out by an earlier make hosttests.
package-sim: hosttests-begin
	Installer/build-pkg.sh --sim $(VERSION)
	tools/check-package.sh --sim build/sim/$(PKG_FILE) $(VERSION) build/sim/$(ZIP_FILE_SIM)

# Sixty Control Panel.app (SwiftUI, universal, macOS 12+), in the repository root (tools/controlpanel/build-app.sh)
controlpanel:
	tools/controlpanel/build-app.sh

# controlpaneltest: the control panel on the app's own source, with a stand-in driver and mixer in place of CoreAudio and
# the USB registry, and its BoxModel against the driver (tools/controlpanel/driver-facts.m, built with its source),
# device.sh and the plug-in (tools/controlpanel/test-control-panel.sh)
controlpaneltest:
	tools/controlpanel/test-control-panel.sh

# sixtysim: drives the debug driver's simulated mixer (tools/sim/sixtysim.m, docs/SIMULATOR.md), both slices,
# with its replay of a tester's results (tools/sim/replay.m). Only the debug run-through package (make
# package-sim) carries it; make package never builds it.
sixtysim: $(SIMDATA_H) $(SCHEMA_H)
	$(CC_BOTH) $(CFLAGS) -Iplugin $(SIMDATA_INC) -framework Foundation -framework CoreAudio tools/sim/sixtysim.m tools/sim/replay.m -o sixtysim

# the test kit's box tables (tools/kit/boxes/*.json: each box's models, questions, steps and texts) as one C header,
# included at the end of tools/kit/steps.m; KIT_DEFAULT_BOX is the box a real run tests, this driver's
KIT_DEFAULT_BOX = sixty
KITBOXES_H = build/gen/KitBoxes.h
$(KITBOXES_H): $(wildcard tools/kit/boxes/*.json) tools/kit/gen-boxes.py tools/kit/kit.h
	@mkdir -p build/gen
	python3 -I tools/kit/gen-boxes.py $@ $(KIT_DEFAULT_BOX) $(wildcard tools/kit/boxes/*.json)

# sixtykit: the community test kit (docs/COMMUNITY-TESTING.md, tools/kit/), both slices. It reuses the
# passthrough client, the latency tools' device helpers and the MIDI driver's Hidi and UMP conversion.
KIT_SRC = tools/kit/sixtykit.m tools/kit/kit.m tools/kit/steps.m tools/kit/labels.m tools/kit/backend_real.m tools/kit/backend_sim.m \
          tools/kit/backend_sim_box.m tools/SixtyPassthrough.m midi/hidi.c midi/ump.c
kit: $(SIMDATA_H) $(KITBOXES_H) tools/kit/steps_box.inc.m
	$(CC_BOTH) $(CFLAGS) -Itools -Iplugin -Imidi -Itools/latency $(SIMDATA_INC) -framework Foundation \
	    -framework CoreAudio -framework CoreMIDI -framework IOKit -framework SystemConfiguration -framework AVFoundation $(KIT_SRC) -o sixtykit

# kittest: the kit simulated for every model, non-interactively (tools/kit/kittest.py): every question in
# docs/OPEN-QUESTIONS.md has its record, the results file matches its schema, nothing private is in it, and
# the kit sends nothing it may not. Opens no device.
kittest: kit
	python3 -I tools/kit/kittest.py

# sixtyapitest: checks an Api framework as Serato DJ Pro 2.5.5 uses it, with or without its mixer:
#   ./sixtyapitest 61|62|68 [path], and arch -x86_64 ./sixtyapitest ... for the slice Serato loads
apitest:
	$(CC_BOTH) -O2 $(WARN) $(OLDEST) tools/sixtyapitest.c -o sixtyapitest
	tools/check-macos-calls.sh sixtyapitest

# sixctest: host-side checks of the driver's MIDI settings property, 'sixc' (tools/test-sixc.m)
sixctest:
	@mkdir -p build
	$(CC_BOTH) $(CFLAGS) -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost tools/test-sixc.m -o build/test-sixc
	build/test-sixc

# uidtest: each model's device and model UIDs, built by the shared rule from plugin/SixtyModels.h, against the last
# release's: users' settings are kept under them (tools/test-model-uids.c)
uidtest:
	@mkdir -p build
	$(CC) $(CFLAGS) -Iplugin -Itools tools/test-model-uids.c -o build/test-model-uids
	build/test-model-uids

# facts: tools/facts.sh, the mixers' facts for the shell tools, written from the model table (plugin/SixtyModels.h, through
# tools/facts.c). Run it after changing the table, and commit the file with it: factstest fails until then.
facts:
	@mkdir -p build
	$(CC) $(CFLAGS) -Iplugin -Itools tools/facts.c -o build/facts
	build/facts > tools/facts.sh

# factstest: tools/facts.inc.c on stand-in tables (tools/test-facts.c), and the committed tools/facts.sh what make facts
# writes from the table now
factstest:
	@mkdir -p build
	$(CC) $(CFLAGS) -Iplugin -Itools tools/test-facts.c -o build/test-facts
	build/test-facts 2> /dev/null
	$(CC) $(CFLAGS) -Iplugin -Itools tools/facts.c -o build/facts
	@build/facts > build/facts.sh && cmp -s build/facts.sh tools/facts.sh && echo "PASS  tools/facts.sh is what make facts writes from the table" || \
	  { echo "FAIL  tools/facts.sh isn't what make facts writes from plugin/SixtyModels.h: run make facts, and commit tools/facts.sh"; exit 1; }

# usbmatchtest: host-side checks of how the driver finds a mixer in the USB registry (tools/test-usb-match.m:
# the driver's source against the USB devices this Mac has attached; nothing is opened)
usbmatchtest:
	@mkdir -p build
	$(CC_BOTH) $(CFLAGS) -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost tools/test-usb-match.m -o build/test-usb-match
	build/test-usb-match

# sixstest: host-side checks of the debug driver's simulated mixer (tools/test-sixs.m: the driver's source with
# SIXTY_DEBUG and a stand-in host), and of a replay of the kit's simulated results zips (sixtysim's replay
# loader, tools/sim/replay.m); then a release build of the same source must have none of it, on either slice
# (tools/check-sim.sh: no sim_ symbol, no 'sixS' marker)
SIXSTEST_RELEASE = build/test-sixs-release
sixstest: $(SIMDATA_H) $(SCHEMA_H) kit
	@mkdir -p build
	$(CC_BOTH) $(CFLAGS) -DSIXTY_DEBUG=1 $(SIMDATA_INC) -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost tools/test-sixs.m tools/sim/replay.m -o build/test-sixs
	build/test-sixs
	$(CC_BOTH) -bundle $(CFLAGS) -Iplugin -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost plugin/SixtyDevice.m -o $(SIXSTEST_RELEASE)
	tools/check-sim.sh absent $(SIXSTEST_RELEASE)

# apisettest: host-side checks of how the Api frameworks call the MIDI-setting callbacks (tools/test-api-settings.m), with
# CoreAudio's calls answered by the test's stand-in for the driver: CoreAudio isn't linked, so no call can reach the HAL
apisettest:
	@mkdir -p build
	$(CC_BOTH) $(CFLAGS) -framework Foundation -framework IOKit -Iplugin tools/test-api-settings.m -o build/test-api-settings
	build/test-api-settings

# apicoretest: SixtyApi on the shared Api core (tools/RaneApiCore.inc.m), against a stand-in driver and mixer: the shared
# cases (tools/test-api-core.inc.m: handles, the port status at connect and asked, reports to each handle, Rane's return
# codes, closing, the wait for a mixer the driver hasn't opened, and, as SixtyApi asks the mixer 0x13 at connect: answered,
# on to 0x45; refused, {0, 0} and no 0x45; a boot device, port 1) and SixtyApi's own (tools/test-api-core.m), built for
# each model. CoreAudio's calls are answered by the test's stand-in: CoreAudio isn't linked, so no call can reach the HAL
APICORE_MODELS = 61 62 68
apicoretest:
	@mkdir -p build
	@for m in $(APICORE_MODELS); do \
	  echo "$(CC) $(CFLAGS) -DSIXTY_API_MODEL=$$m -framework Foundation -framework IOKit -Iplugin -Itools tools/test-api-core.m -o build/test-api-core-$$m"; \
	  $(CC) $(CFLAGS) -DSIXTY_API_MODEL=$$m -framework Foundation -framework IOKit -Iplugin -Itools tools/test-api-core.m -o build/test-api-core-$$m || exit 1; \
	  echo "== SixtyApi, model $$m"; build/test-api-core-$$m || exit 1; \
	done

# latency and glitch test tools (tools/latency/README.md), built into tools/latency/bin, both slices
LATENCY_TOOLS = rtlat sinetest chancheck chtone chrec devprobe setrate sixtydbg meters startcheck memload listencheck devlist
latency: $(addprefix tools/latency/bin/,$(LATENCY_TOOLS))
	tools/check-macos-calls.sh $^

tools/latency/bin/%: tools/latency/%.c tools/latency/common.h tools/latency/run.h plugin/SixtyModels.h plugin/RaneModel.h
	@mkdir -p tools/latency/bin
	$(CC_BOTH) -O2 $(WARN) $(OLDEST) -Iplugin -framework CoreAudio -framework CoreFoundation $< -o $@

# the hardware tests in one run (tools/hwtest.sh, the SL drivers' shared script: only its device block is the
# Sixty's), on the installed driver with a mixer attached (install a debug build first, make install DEBUG=1, to
# also run the debug-only tests). With no mixer, one in its firmware updater, or the simulated mixer on, it
# stops (exit 2). It builds sixtydump for its live reads and sixtyflash for its read-only firmware checks
# (--check, which changes nothing):
#   make hwtest ARGS="--loopback"   with the loopback set up through the mixer (tools/latency/README.md);
#                                   add --no-physical to leave out the steps that need someone at the mixer
#                                   (sleep, unplug and replug)
hwtest: panel dump apitest latency flash kit
	tools/hwtest.sh $(ARGS)

# a whole validation pass in one window (tools/validate.sh, the SL drivers' shared script; docs/TEST-DESIGN.md
# goal 1a): it installs the debug build and then the release package itself (administrator approval once),
# captures the driver's log, runs every automatic check, the steps at the mixer last, and prints one summary. It
# opens with the setup and when you're needed (the times its device block gives), and checks the setup
# before the long automatic part; the package installed once before. ARGS="--package <pkg>" tests a given package.
# "--only-<section>" or "--no-<section>" runs a part of it, which then isn't a full validation; "--help" lists the
# sections.
validate: panel dump apitest latency kit
	tools/validate.sh $(ARGS)

# several boxes' validation passes at the same time, for the maintainers (docs/MAINTAINING.md, "Box runs"): this
# checkout's mixer, then each of WITH's, all attached to this Mac:
#   make validate-together WITH="<SL 2 checkout> <SL 4 checkout>"
validate-together:
	tools/validate-together.sh "$(CURDIR)" $(WITH) $(ARGS)

# the box's life on USB that needs someone at the box (tools/lifecycle.sh): a cold plug with Audio MIDI Setup open, a
# restart idle and while streaming, a replug within 2 s, StartIO during an unplug; this checkout's mixer and each of
# WITH's, all attached to this Mac at once, on their installed drivers (the debug builds, for every check):
#   make lifecycle WITH="<SL 2 checkout> <SL 4 checkout>"   ARGS="--only <step>..." for some steps
lifecycle: latency
	tools/lifecycle.sh $(WITH) $(ARGS)

# lifecycletest: tools/lifecycle.sh's whole run, every step, on stand-ins for the mixers, their drivers and the person at
# them, about 2 minutes (tools/test-lifecycle.sh); with WITH, for this checkout's mixer and each of WITH's at once:
#   make lifecycletest WITH="<SL 2 checkout> <SL 4 checkout>"
lifecycletest:
	tools/test-lifecycle.sh $(WITH)

# hwtesttest: tools/hwtest.sh's runs on stand-ins for the mixer, its driver, the latency tools and the person at it, case
# by case (a whole run, a release build's, nobody at the mixer, faults each test must catch), about 2 minutes, the cases
# side by side (tools/test-hwtest.sh); CASES="<case>..." for only those.
hwtesttest:
	tools/test-hwtest.sh $(CASES)

# togethertest: tools/validate-together.sh's whole run, for this checkout's mixer and each of WITH's boxes, on stand-ins
# for the boxes, their drivers, the Mac and the person at them, case by case (a whole run, nobody there, a failing box, a
# stuck install, ^C...), about 20 minutes, up to five cases side by side (tools/test-together.sh); not in hosttests:
#   make togethertest WITH="<SL 2 checkout> <SL 4 checkout>"   CASES="<case>..." for only those
togethertest:
	tools/test-together.sh $(WITH) -- $(CASES)

# the run-through on a Mac with no mixer, in one window with one sudo prompt (tools/runthrough.sh;
# docs/TEST-DESIGN.md, goal 1a): it builds both packages, installs the debug run-through package and
# walks through the simulated mixer (sixtysim's scripts, the control panel, the test kit), uninstalls it, then
# installs and checks the release package and uninstalls it, and compares a snapshot of the Mac before and
# after. It restarts coreaudiod and MIDIServer at each install and uninstall. ARGS="--no-kit" leaves out the kit;
# ARGS="--package FILE" tests that release package instead of building one, with VERSION=x.y.z before make for one built
# with its own version.
runthrough:
	tools/runthrough.sh $(ARGS)

# mixtest: plugin/engine/samples.h in the mixers' format (plugin/SixtyMix.h): data that isn't audio silenced, the
# samples both ways, on the host: no mixer needed (tools/test-mix.c)
mixtest:
	@mkdir -p build
	$(CC) -O2 $(WARN) -Iplugin tools/test-mix.c -o build/test-mix
	build/test-mix

# simtest: the simulator's scripts (tools/sim/scripts/*.sim) end to end with no mixer and no install: each through
# sixtysim's own command code to the debug driver's source in one process, with a stand-in host
# (tools/test-sim.m, docs/SIMULATOR.md, "Scripts"). The same scripts run against an installed debug driver
# with sixtysim script.
simtest: $(SIMDATA_H) $(SCHEMA_H)
	@mkdir -p build
	$(CC_BOTH) $(CFLAGS) -DSIXTY_DEBUG=1 -DSIXTYSIM_EMBED $(SIMDATA_INC) -Iplugin -Itools/sim -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost tools/test-sim.m tools/sim/sixtysim.m tools/sim/replay.m -o build/test-sim
	build/test-sim tools/sim/scripts

# flashargstest: sixtyflash's argument rules (exactly one action, and the options that go with it), on a
# build that stops after parsing them: reads no image and touches no device (tools/firmware/test-sixtyflash-args.sh);
# and the guard against an attached Rane device, against a stand-in ioreg (tools/firmware/test-rane-attached.sh)
flashargstest:
	tools/firmware/test-sixtyflash-args.sh
	tools/firmware/test-rane-attached.sh

# flashstandintest: every way out of sixtyflash, its last line and what it would send, on a build whose mixer is a
# stand-in. It runs the writing paths, so it isn't run while a Rane device is attached, and says so
# (tools/firmware/test-sixtyflash-standin.sh). In hosttests.
flashstandintest:
	tools/firmware/test-sixtyflash-standin.sh

# dumpargstest: sixtydump's argument rules, --help and --version, on a build that stops after parsing them: reads no
# image and looks for no device (tools/test-sixtydump-args.sh)
dumpargstest:
	tools/test-sixtydump-args.sh

# analyze: the Clang static analyzer over everything built from C and Objective-C, each with its own build's flags, in
# each slice: the driver (release and debug), the MIDI driver, the Api frameworks (each model), sixtypanel,
# SixtyPassthrough, sixtydump, sixtyflash, macos-calls, sixtyapitest, the latency tools, the kit, sixtysim, and the host
# tests that build the driver's, the Api frameworks', the MIDI driver's or a tool's own source (faulttest release and
# debug, controlpaneltest's driver facts, and the flasher's and the dump tool's argument builds among them; the
# flasher's stand-in build, which test-sixtyflash-standin.sh makes in a temporary tree, aside). A finding stops it
# (-analyzer-werror); a proven false alarm is told so in the code, with its reason. A stand-in's leak must be found
# first, so a run that checks nothing can't pass. check-package runs it (check 21).
ANALYZE = $(CC) --analyze --analyzer-output text -Xanalyzer -analyzer-werror
analyze1 = for a in arm64 x86_64; do $(ANALYZE) -arch $$a $(1) -o /dev/null || exit 1; done
ANALYZE_KIT = $(CFLAGS) -Itools -Iplugin -Imidi -Itools/latency $(SIMDATA_INC)
ANALYZE_TEST = $(CFLAGS) -Iplugin -Itools -Imidi
ANALYZE_TESTS = test-capture test-reports test-midi-push test-sixc test-usb-match test-api-settings test-panel-peaks \
                test-panel-commands
analyze: $(SIMDATA_H) $(SCHEMA_H) $(KITBOXES_H)
	@mkdir -p build && printf '#include <stdlib.h>\nint main(void) { char *p = malloc(8); return p != 0; }\n' > build/analyze-standin.c
	@if $(ANALYZE) build/analyze-standin.c -o /dev/null 2>/dev/null; then echo "analyze: FAIL: a stand-in's leak isn't found"; exit 1; fi
	@$(call analyze1,$(CFLAGS) -fobjc-arc-exceptions -Iplugin plugin/SixtyDevice.m)
	@$(call analyze1,$(CFLAGS) -fobjc-arc-exceptions -DSIXTY_DEBUG=1 $(SIMDATA_INC) -Iplugin plugin/SixtyDevice.m)
	@for f in $(MIDI_SRC); do $(call analyze1,$(MIDI_CFLAGS) -fvisibility=hidden -DSIXTY_VERSION=\"$(VERSION)\" $$f); done
	@for m in 61 62 68; do $(call analyze1,$(CFLAGS) -fvisibility=hidden -Iplugin -DSIXTY_API_MODEL=$$m tools/SixtyApi.m); done
	@$(call analyze1,$(CFLAGS) -Itools -Iplugin tools/sixtypanel.m)
	@$(call analyze1,$(CFLAGS) -Itools -Iplugin tools/SixtyPassthrough.m)
	@$(call analyze1,$(CFLAGS) -Itools -Iplugin tools/sixtydump.m)
	@$(call analyze1,$(CFLAGS) -Itools -Iplugin tools/firmware/sixtyflash.m)
	@$(call analyze1,-fobjc-arc -O2 $(WARN) -mmacosx-version-min=12.0 tools/macos-calls.m)
	@$(call analyze1,-O2 $(WARN) $(OLDEST) tools/sixtyapitest.c)
	@for t in $(LATENCY_TOOLS); do $(call analyze1,-O2 $(WARN) $(OLDEST) -Iplugin tools/latency/$$t.c); done
	@for f in $(filter-out tools/SixtyPassthrough.m midi/%,$(KIT_SRC)); do $(call analyze1,$(ANALYZE_KIT) $$f); done
	@for f in tools/sim/sixtysim.m tools/sim/replay.m; do $(call analyze1,$(CFLAGS) -Iplugin $(SIMDATA_INC) $$f); done
	@for t in $(ANALYZE_TESTS); do $(call analyze1,$(ANALYZE_TEST) tools/$$t.m); done
	@$(call analyze1,$(CFLAGS) -fobjc-arc-exceptions -Iplugin tools/test-usb-faults.m)
	@$(call analyze1,$(CFLAGS) -fobjc-arc-exceptions -DSIXTY_DEBUG=1 $(SIMDATA_INC) -Iplugin tools/test-usb-faults.m)
	@$(call analyze1,$(CFLAGS) -DARMFLASH_ARGS_ONLY -Itools -Iplugin tools/firmware/sixtyflash.m)
	@$(call analyze1,$(CFLAGS) -DSIXTYDUMP_ARGS_ONLY -Itools -Iplugin tools/sixtydump.m)
	@$(call analyze1,$(ANALYZE_TEST) -DSIXTY_DEBUG=1 $(SIMDATA_INC) tools/test-sixs.m)
	@for f in tools/test-sim.m tools/sim/sixtysim.m; do $(call analyze1,$(ANALYZE_TEST) -DSIXTY_DEBUG=1 -DSIXTYSIM_EMBED $(SIMDATA_INC) -Itools/sim $$f); done
	@for m in $(APICORE_MODELS); do $(call analyze1,$(ANALYZE_TEST) -DSIXTY_API_MODEL=$$m tools/test-api-core.m); done
	@$(call analyze1,$(MIDI_CFLAGS) tools/test-midi.c)
	@$(call analyze1,-O2 $(WARN) -Iplugin tools/test-mix.c)
	@$(call analyze1,$(CFLAGS) -Iplugin tools/controlpanel/driver-facts.m)
	@echo "analyze: PASS"

clean:
	rm -f SixtyDevice SixtyOneApi SixtyTwoApi SIXTY-EIGHTApi sixtyapitest sixtypanel sixtydump sixtyflash sixtykit sixtysim
	rm -rf SixtyMidiDriver.plugin build "Sixty Control Panel.app" tools/latency/bin

.PHONY: format facts factstest uidtest hwtesttest togethertest lifecycletest hosttests-begin analyze dumpargstest hosttests all plugin check-kernel-buffers check-txlists macos-calls install validate validate-together lifecycle runthrough paneltest captest reporttest faulttest controlpaneltest usbmatchtest miditest midipushtest sixctest apisettest apicoretest sixstest midi api apitest panel dump flash controlpanel latency hwtest package package-sim kit kittest sixtysim simtest mixtest clean flashargstest flashstandintest
