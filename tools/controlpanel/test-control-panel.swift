// test-control-panel.swift — the Sixty-series' part of controlpaneltest: its stand-in mixer, and its own checks. The checks
// every box shares, and the stand-in driver, are in test-panel-core.swift, which test-control-panel.sh builds with this and
// the app's own source. The Sixty's own checks:
//   - the input safety offset menu on a controller that reads input early: 1.5 ms the default;
//   - the Sound Settings link, for this macOS (the macOS 12 one only on macOS 12);
//   - climbing input counts with no wait between the window's updates: told at the next change;
//   - which model it shows with no device from the driver, from the USB registry; a model listed, its status in the
//     firmware updater; each model listed, with its MIDI settings;
//   - each model's meters: as many as its channels in and out, and the driver's meters of that count taken, one short
//     refused; a model with more channels in place of one with fewer, the window open, and back;
//   - the MIDI section: for each model, the settings its row offers (the beat clock's switches, or the channels' menus) while
//     the driver has them, and its footer, on where the inputs' signals are chosen; a channel chosen in a menu writes that
//     menu's field; a setting changed writes the one field, for the model shown, and shows the settings read again; a write
//     the driver refuses is said; the driver's notice of a change ('sixc') has them read again.

import AppKit
import CoreAudio
import SwiftUI

/// The Sixty-series mixer behind the stand-in driver, of the model Standin.model names, and the driver's own properties for
/// it: its MIDI settings ('sixc'), which the driver keeps, not the mixer, and its meters ('sixm'). The app sends a Sixty-series
/// mixer no commands, and no model reports a power supply (plugin/SixtyModels.h: reports_power).
enum BoxStandin {
    static var bootMode = false   // the mixer is in its firmware updater, as the driver's status says
    static var streaming = true
    /// Rane's defaults (SIXTY_MIDI_SETTINGS_DEFAULT, which Swift doesn't import): channel 1 both ways, beat clock from the computer.
    static let ranes = SixtyMidiSettings(in_channel: 1, out_channel: 1, clock_send: 0, clock_receive: 1)
    static var midi: SixtyMidiSettings? = ranes   // the model's MIDI settings; nil: the driver has none
    static var midiReads = 0   // reads of them
    static var midiWrites: [SixtyMidiSettingsWrite] = []   // writes of them, each as sent
    static var refuses = false   // the driver refuses a write of them
    static var meters = false   // the driver serves the model's meters
    static var meterCount: Int?   // ... as many as this; nil: one for each of its channels in and out

    /// The driver has no volume of its own: the mixers have their own faders and master level.
    static let volume = false

    /// The product ID of the model attached.
    static var pid: UInt32 { UInt32(Boxes.all[Standin.model].productIDs[0]) }

    /// The mixer's part of the driver's status: its model, streaming, its rate, its serial number (the same on every mixer),
    /// USB port A connected, and the offset the driver chooses; in its firmware updater, only the model and that.
    static func status(_ p: inout RaneStatusPacket) {
        guard !bootMode else { p = RaneStatusPacket(); p.model_pid = pid; p.boot_mode = 1; return }
        p.model_pid = pid; p.streaming = streaming ? 1 : 0; p.box_rate = 48000
        withUnsafeMutableBytes(of: &p.serial) { $0.copyBytes(from: Array("RH.01.00".utf8)) }
        p.port_a = 1; p.in_safety_auto_us = 1500
    }
    /// The driver's own properties: the model's MIDI settings where it has them, and its meters, silent, where it serves them.
    static func property(_ s: AudioObjectPropertySelector) -> [UInt8]? {
        switch s {
        case Midi.property:
            guard let settings = midi else { return nil }
            midiReads += 1
            var block = SixtyMidiSettingsBlock(model_pid: pid, channel_sets: 0, clock_sets: 0, s: settings)
            return withUnsafeBytes(of: &block) { [UInt8]($0) }
        case Driver.propMeters:
            guard meters else { return nil }
            let row = rane_model_at(Standin.model).pointee
            return [UInt8](repeating: 0, count: (meterCount ?? Int(row.nch_in) + Int(row.nch_out)) * MemoryLayout<Float32>.size)
        default: return nil
        }
    }
    /// A write of the MIDI settings, as the driver takes it: the fields it names, for the model attached, unless it refuses.
    /// Any other property the app writes isn't the mixer's.
    static func set(_ s: AudioObjectPropertySelector, _ value: UnsafeRawPointer) -> OSStatus? {
        guard s == Midi.property else { return nil }
        let bytes = value.load(as: Unmanaged<CFData>.self).takeUnretainedValue() as Data
        var w = SixtyMidiSettingsWrite()
        guard bytes.count == MemoryLayout<SixtyMidiSettingsWrite>.size else { return kAudioHardwareBadPropertySizeError }
        _ = withUnsafeMutableBytes(of: &w) { bytes.copyBytes(to: $0) }
        midiWrites.append(w)
        guard !refuses, Standin.attached, w.model_pid == pid, var settings = midi else { return kAudioHardwareIllegalOperationError }
        if w.fields & UInt32(SIXTY_MIDI_FIELD_IN_CHANNEL) != 0 { settings.in_channel = w.s.in_channel }
        if w.fields & UInt32(SIXTY_MIDI_FIELD_OUT_CHANNEL) != 0 { settings.out_channel = w.s.out_channel }
        if w.fields & UInt32(SIXTY_MIDI_FIELD_CLOCK_SEND) != 0 { settings.clock_send = w.s.clock_send }
        if w.fields & UInt32(SIXTY_MIDI_FIELD_CLOCK_RECEIVE) != 0 { settings.clock_receive = w.s.clock_receive }
        midi = settings
        return noErr
    }
    /// Back on USB: running its firmware, streaming. No mixer reports a power supply, so power is ignored.
    static func plug(power on: Bool) { bootMode = false; streaming = true; Standin.plugged() }
    /// No mixer reports its power supply: nothing changes.
    static func supply(_ on: Bool) {}
    /// Firmware older than the first model's newest (the Sixty-One's 1.20): 1.12, which Rane's earlier drivers carry
    /// (docs/FIRMWARE-HISTORY.md, "The Sixty-One").
    static let oldFirmware = (major: 1, minor: 12)
    /// A change in the status, for the window to be told of: streaming stops or starts.
    static func change() { streaming.toggle() }
}

enum BoxTest {
    /// The CPU 100 meter ticks may take: the Sixty-One's 20 meters, in the whole window, take 25 to 28 ms on an Apple silicon
    /// Mac.
    static let cpuLimitMs = 60.0

    /// The Sixty's own checks, each on its own panel; then the stand-in as the shared checks expect it.
    @MainActor static func checks(_ check: Check) {
        autoreleasepool {
            let shared = Driver.boxOnUSB
            /// The model in the USB registry (an index in boxModels); nil: none.
            func onUSB(_ model: Int?) {
                Driver.boxOnUSB = {
                    model.map {
                        Boxes.current = $0; return true
                    } ?? false
                }
            }
            /// The model whose device the driver lists; nil: none.
            func listed(_ model: Int?) { if let model { Standin.model = model; Standin.attached = true } else { Standin.attached = false } }
            let one = boxModels.firstIndex { $0.productIDs[0] == 0x0011 }!, two = boxModels.firstIndex { $0.productIDs[0] == 0x0009 }!
            let four = boxModels.firstIndex { $0.productIDs[0] == 0x0017 }!
            // The input safety offset menu on a controller that reads input early, where the driver chooses 1.5 ms.
            let i = BoxState.InputHealth(safetyUs: 1500, safetyAutoUs: 1500, earlyRead: 1, hubs: 0, late: 0, lost: 0, lostAt: nil, damaged: 0, damagedAt: nil)
            check(
                "on any other controller", PanelView.safetyChoices(i).map { PanelView.ms($0) + PanelView.safetyNote($0, i) }.joined(separator: ", "),
                "0.5 ms (not recommended), 1 ms (not recommended), 1.5 ms (default), 2 ms, 3 ms, 4 ms, 8 ms")
            // The Sound Settings link: System Settings' Sound pane from macOS 13, System Preferences' on macOS 12.
            let pane: String
            if #available(macOS 13, *) { pane = "x-apple.systempreferences:com.apple.Sound-Settings.extension" } else { pane = "x-apple.systempreferences:com.apple.preference.sound" }
            check("the Sound Settings link on this macOS", Driver.soundSettings?.absoluteString ?? "none", pane)
            // Climbing input counts: the window is told as a warning first shows, then, with no wait between its updates, at
            // the next change.
            listed(four)
            let m = PanelModel()
            var told = 0
            let counted = m.objectWillChange.sink { _ in told += 1 }
            for _ in 0..<10 { Standin.late += 7; m.refresh() }
            PanelModel.countsEveryForTest = 0
            Standin.late += 7; m.refresh()
            check("late input climbing, then with no wait, at the next change: the window told", "\(told)", "2")
            counted.cancel(); Standin.late = 0; PanelModel.countsEveryForTest = nil; m.refresh()
            // With no device from the driver: the model on USB it names; with one, the model its device's UID names, in its
            // firmware updater if its status says so.
            let states: [(String, Bool, Int?, Int?, Bool, String)] = [
                ("the driver not loaded, a Sixty-Two on USB", false, nil, two, false, "driverMissing(Sixty-Two)"),
                ("the driver loaded, a Sixty-Two on USB it doesn't list", true, nil, two, false, "unlisted(Sixty-Two)"),
                ("a Sixty-Two listed, its status in the updater", true, two, nil, true, "bootloader(Sixty-Two)"),
            ]
            for (what, loaded, model, usb, boot, want) in states {
                Standin.loaded = loaded; listed(model); onUSB(usb); BoxStandin.bootMode = boot
                check(what, named(PanelModel().state), want)
            }
            (Standin.loaded, BoxStandin.bootMode) = (true, false); Driver.boxOnUSB = shared
            // Each model listed: shown as connected, with its MIDI settings where it has some (the Sixty-One's and Sixty-Eight's
            // channels, the Sixty-Two's and Sixty-Four's beat clock).
            for (i, model) in boxModels.enumerated() {
                listed(i)
                check("a \(model.name) listed", named(PanelModel().state), "connected(\(model.name), MIDI settings)")
            }
            // Each model's meters: one for each of its channels in and out, and the driver's meters of that count taken (a count
            // the panel doesn't expect would leave every meter at rest), one short refused.
            BoxStandin.meters = true
            for (i, model) in boxModels.enumerated() {
                listed(i)
                _ = PanelModel()
                let channels = Int(rane_model_at(i).pointee.nch_in) + Int(rane_model_at(i).pointee.nch_out)
                check(
                    "the \(model.name)'s meters, and the driver's taken", "\(thisBox.meterChannels) \(Driver.meters(Standin.deviceID)?.count ?? 0)",
                    "\(channels) \(channels)")
            }
            BoxStandin.meterCount = thisBox.meterChannels - 1
            check("  the driver's meters one short: refused", Driver.meters(Standin.deviceID).map { "taken, \($0.count)" } ?? "refused", "refused")
            (BoxStandin.meters, BoxStandin.meterCount) = (false, nil)
            // A model with more channels in place of one with fewer, the window open: every meter drawn, at rest until the meters'
            // next read of the driver sizes them for the new model. (A panel's meters are sized for the model shown when it opens:
            // the first panel here shows a Sixty-One, so the second opens with a Sixty-One's.)
            listed(one)
            _ = PanelModel()
            let open = PanelModel()
            listed(four)
            open.refresh()
            let window = laidOut(open)
            check("a Sixty-Four in place of a Sixty-One, the window open: its meters drawn", "\(count(MeterBar.self, in: window))", "22")
            listed(one)
            open.refresh(); window.layoutSubtreeIfNeeded()
            check("  then the Sixty-One again: its meters drawn", "\(count(MeterBar.self, in: laidOut(open)))", "20")
            // The MIDI section, for each model: its settings' rows while the driver has them (the window taller than with the one
            // row that says it has none), the beat clock's two switches on a model that offers the beat clock, and the channels' two
            // menus on one that offers those, as its row says.
            let offered: [Int: String] = [0x0011: "channels", 0x0009: "beat clock", 0x0017: "beat clock", 0x0004: "channels"]
            for (i, model) in boxModels.enumerated() {
                listed(i)
                BoxStandin.midi = nil
                let without = laidOut().fittingSize.height
                BoxStandin.midi = BoxStandin.ranes
                let view = laidOut()
                let switches = count(NSSwitch.self, in: view), menus = channelMenus(view).count
                let drawn = view.fittingSize.height <= without ? "no MIDI rows" : switches == 2 && menus == 0 ? "beat clock" : switches == 0 && menus == 2 ? "channels" : "\(switches) switches, \(menus) menus"
                check("the \(model.name)'s MIDI section", drawn, offered[model.productIDs[0]] ?? "none")
            }
            // Its footer: where the inputs' signals are chosen, on the Sixty-Two and Sixty-Four, whose own menus choose them; none on
            // the others, where only Rane's control panel does.
            for (i, model) in boxModels.enumerated() {
                listed(i)
                _ = PanelModel()
                let onMixer = [0x0009, 0x0017].contains(model.productIDs[0])
                check("the \(model.name)'s MIDI footer", Midi.note, onMixer ? "Which signal each input carries is chosen on the mixer." : "")
            }
            // A channel chosen in each of a Sixty-One's menus: the one field that menu is for, written.
            listed(one)
            for (name, field) in [("Channel from the mixer", SIXTY_MIDI_FIELD_OUT_CHANNEL), ("Channel to the mixer", SIXTY_MIDI_FIELD_IN_CHANNEL)] {
                BoxStandin.midiWrites = []
                let view = laidOut()
                let menu = channelMenus(view).first { $0.cell?.accessibilityLabel() == name }
                menu?.selectItem(withTitle: "5")
                menu.map { _ = $0.sendAction($0.action, to: $0.target) }
                check(
                    "\(name), 5 chosen in its menu: the write",
                    BoxStandin.midiWrites.map { "fields \($0.fields) channel \(Int($0.fields) == SIXTY_MIDI_FIELD_OUT_CHANNEL ? $0.s.out_channel : $0.s.in_channel)" }.joined(separator: ", "),
                    "fields \(field) channel 5")
            }
            BoxStandin.midi = BoxStandin.ranes
            // A setting changed, on a Sixty-Four: the one field written, for the Sixty-Four, and the settings read again and shown.
            listed(four)
            let panel = PanelModel()
            BoxStandin.midiWrites = []
            let reads = BoxStandin.midiReads
            panel.setMidi(SIXTY_MIDI_FIELD_CLOCK_SEND, 1)
            check(
                "beat clock to the computer switched on: the write", BoxStandin.midiWrites.map { String(format: "pid 0x%04x fields %u send %d", $0.model_pid, $0.fields, $0.s.clock_send) }.joined(separator: ", "),
                "pid 0x0017 fields \(SIXTY_MIDI_FIELD_CLOCK_SEND) send 1")
            check("  the settings read again and shown", "\(BoxStandin.midiReads - reads) \(own(panel))", "1 [1, 1, 1, 1]")
            check("  no notice", panel.notice ?? "no notice", "no notice")
            // A write the driver refuses: said, and the settings as the driver has them.
            BoxStandin.refuses = true
            panel.setMidi(SIXTY_MIDI_FIELD_CLOCK_RECEIVE, 0)
            check("a write the driver refuses: the notice", panel.notice ?? "no notice", "The MIDI setting wasn't changed: the driver refused it.")
            check("  the settings shown", own(panel), "[1, 1, 1, 1]")
            BoxStandin.refuses = false
            // A change by another client: the driver announces it ('sixc'), and the panel reads the settings again and shows them.
            BoxStandin.midi?.clock_receive = 0
            let readsBefore = BoxStandin.midiReads
            check("the panel listens to the driver's notice of a change of the MIDI settings", Standin.listeners[Midi.property] == nil ? "no" : "yes", "yes")
            var address = Driver.address(Midi.property)
            Standin.listeners[Midi.property]?(1, &address)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            check("  on the notice: read again, and shown", "\(BoxStandin.midiReads - readsBefore) \(own(panel))", "1 [1, 1, 1, 0]")
            // The driver's settings as at the start (Standin.reset puts back the rest).
            BoxStandin.midi = BoxStandin.ranes
        }
    }
    /// The state, as the checks name it: its case and the model shown.
    @MainActor static func named(_ state: PanelState) -> String {
        switch state {
        case .driverMissing(let onUSB): return "driverMissing(\(onUSB ? thisBox.name : "none"))"
        case .noBox: return "noBox"
        case .unlisted: return "unlisted(\(thisBox.name))"
        case .bootloader: return "bootloader(\(thisBox.name))"
        case .connected(let box): return "connected(\(thisBox.name), \(box.own?.isEmpty == false ? "MIDI settings" : "no MIDI settings"))"
        }
    }
    /// The MIDI settings a panel shows, as BoxState.own holds them; "none" with no mixer connected.
    @MainActor static func own(_ m: PanelModel) -> String {
        guard case .connected(let box) = m.state else { return "none" }
        return box.own.map { "\($0)" } ?? "none"
    }
    /// The MIDI channels' menus in a view's tree: those offering Off and the 16 channels.
    @MainActor static func channelMenus(_ view: NSView) -> [NSPopUpButton] {
        ControlPanelTest.menus(view).filter { $0.itemTitles == (0...16).map(Midi.channelName) }
    }
    /// How many views of a class are in a view's tree.
    @MainActor static func count<T: NSView>(_ kind: T.Type, in view: NSView) -> Int {
        (view is T ? 1 : 0) + view.subviews.reduce(0) { $0 + count(kind, in: $1) }
    }
    /// The window's content as the app shows the stand-in's mixer (in a new panel's first refresh, or a panel given), laid out in
    /// a window that isn't shown. The panel's own refresh doesn't run meanwhile (no run loop), so it stays as it is.
    @MainActor static func laidOut(_ panel: PanelModel? = nil) -> NSView {
        let model = panel ?? PanelModel()
        let view = NSHostingView(rootView: PanelView(model: model).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = thisBox.appName; window.contentView = view; window.setContentSize(view.fittingSize); view.layoutSubtreeIfNeeded()
        return view
    }
}
