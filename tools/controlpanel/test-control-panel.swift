// test-control-panel.swift: the control panel on a stand-in driver and mixer (make controlpaneltest): no mixer, no driver,
// and neither CoreAudio nor the USB registry. test-control-panel.sh builds it with the app's own source, where the functions
// below take the place of CoreAudio's and IOKit's, as a module's own do over an imported one's, so the app reads the stand-in
// through its own refresh(). Prints PASS or FAIL for each check, and exits 1 if any failed.
//   - the input safety offset menu: its default is what the driver says it chooses, the same before a stream has judged the
//     early read as after, and 1.5 ms from a driver too old to say;
//   - what it warns of about the input: the offset against the early read, where it doesn't work (under 8 ms) and where it isn't
//     possible (USB 2: under the driver's own offset), and nothing at the driver's own; lost input instead of the dropouts it
//     also caused, with the time of the last; dropouts alone; neither;
//   - the window is told only of a change: refreshing a mixer that hasn't changed tells it nothing; climbing input counts,
//     only as a warning first shows, then at most every 5 s;
//   - the meters: 20 updates a second, falling 180 dB a second; green to -12 dB, yellow to -3 dB, red above, along the meter;
//     drawn outside SwiftUI, a meter's bar covers its level's share of its width, a move under a pixel changes no layer, and 100 ticks of 22 meters cost under
//     100 ms of CPU;
//   - the Sound Settings link, for this macOS (the macOS 12 one only on macOS 12);
//   - the macOS 12 views (Legacy), which a newer Mac doesn't otherwise run: System Preferences' Sound pane, and a Sixty-Four's
//     window drawn with their own layout;
//   - why it shows no mixer, from the driver (its plug-in loaded, the device it lists, its status) and the USB registry; and the
//     model it shows, from the device the driver lists, with its MIDI settings where the model has them.

import AppKit
import Combine
import CoreAudio
import IOKit
import SwiftUI

/// The stand-in driver, its device and the mixer on USB.
enum Standin {
    static var loaded = true                 // the driver's plug-in loaded in coreaudiod
    static var listed: Model? = SixtyDriver.model(pid: 0x0017)   // the model whose device the driver lists; nil: none
    static var onUSB: (model: Model, bcd: Int)?   // the mixer in the USB registry; nil: as listed, running its firmware
    static var bootMode = false              // the listed mixer is in its firmware updater, as the driver's status says
    static var streaming = true
    static var firmware: (UInt32, UInt32) = (1, 11)
    static var dropouts: UInt64 = 0, lost: UInt32 = 0     // the input counts the status gives
    static let deviceID = AudioObjectID(77), streamID = AudioObjectID(6)
    static let service = io_service_t(0x5157)

    static func give<T>(_ value: T, _ size: UnsafeMutablePointer<UInt32>, _ out: UnsafeMutableRawPointer) -> OSStatus {
        out.storeBytes(of: value, as: T.self); size.pointee = UInt32(MemoryLayout<T>.size); return noErr
    }
    static func data<T>(_ value: T) -> Unmanaged<CFData> {
        var v = value
        return Unmanaged.passRetained(withUnsafeBytes(of: &v) { Data($0) } as CFData)
    }
    /// The driver's status for the listed mixer, on USB 2 high speed, directly, at 48 kHz.
    static func status(_ m: Model) -> RaneStatusPacket {
        var p = RaneStatusPacket()
        p.model_pid = UInt32(m.pid)
        guard !bootMode else { p.boot_mode = 1; return p }
        p.connected = 1; p.streaming = streaming ? 1 : 0; p.sample_rate = 48000; p.box_rate = 48000
        (p.version_maj, p.version_min) = firmware
        withUnsafeMutableBytes(of: &p.serial) { $0.copyBytes(from: Array("RH.01.00".utf8)) }
        p.port_a = 1; p.usb_link = 2
        p.in_safety_us = 1500; p.in_safety_auto_us = 1500; p.early_read = 1; p.in_dropouts = dropouts; p.in_lost = lost
        p.in_lost_at = lost > 0 ? 1797500000 : 0
        return p
    }
    static func get(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ q: UnsafeRawPointer?,
                    _ size: UnsafeMutablePointer<UInt32>, _ out: UnsafeMutableRawPointer) -> OSStatus {
        switch s {
        case kAudioHardwarePropertyTranslateUIDToDevice:
            let asked = q.map { $0.assumingMemoryBound(to: CFString.self).pointee as String }
            return give(loaded && listed.map { SixtyDriver.deviceUIDPrefix + $0.uid } == asked ? deviceID : AudioObjectID(0), size, out)
        case kAudioHardwarePropertyTranslateBundleIDToPlugIn: return give(AudioObjectID(loaded ? 5 : 0), size, out)
        // The device's latency, 24 frames, and its safety offset, 72: 2.0 ms each way. Its stream's, which has the same
        // selector, none.
        case kAudioDevicePropertyLatency: return give(UInt32(o == streamID ? 0 : 24), size, out)
        case kAudioDevicePropertySafetyOffset: return give(UInt32(72), size, out)
        case kAudioDevicePropertyStreams: return give(streamID, size, out)
        case SixtyDriver.propStatus:
            guard o == deviceID, let m = listed else { return kAudioHardwareBadObjectError }
            return give(data(status(m)), size, out)
        // The listed model's MIDI settings, Rane's defaults, for a model that has some.
        case SixtyDriver.propMidiSettings:
            guard o == deviceID, let m = listed, m.offersChannels || m.offersBeatClock else { return kAudioHardwareUnknownPropertyError }
            return give(data(SixtyMidiSettingsBlock(model_pid: UInt32(m.pid), channel_sets: 0, clock_sets: 0, s: SixtyMidiSettings(in_channel: 1, out_channel: 1, clock_send: 0, clock_receive: 1))), size, out)
        // No reports queued, and no meters.
        default: return kAudioHardwareUnknownPropertyError
        }
    }
}

func AudioObjectGetPropertyData(_ o: AudioObjectID, _ a: UnsafePointer<AudioObjectPropertyAddress>, _ qs: UInt32, _ q: UnsafeRawPointer?,
                                _ size: UnsafeMutablePointer<UInt32>, _ out: UnsafeMutableRawPointer) -> OSStatus {
    Standin.get(o, a.pointee.mSelector, q, size, out)
}
// The checks set nothing on the device.
func AudioObjectSetPropertyData(_ o: AudioObjectID, _ a: UnsafePointer<AudioObjectPropertyAddress>, _ qs: UInt32, _ q: UnsafeRawPointer?,
                                _ size: UInt32, _ value: UnsafeRawPointer) -> OSStatus { fatalError("set a property of the driver") }
/// The USB registry: the stand-in mixer, by the vendor ID and its product ID or alternate one, never this Mac's own devices.
func IOServiceGetMatchingService(_ mainPort: mach_port_t, _ matching: NSDictionary?) -> io_service_t {
    guard let usb = Standin.onUSB ?? Standin.listed.map({ ($0, 0x0100) }), let match = matching as? [String: Any],
          match["idVendor"] as? Int == SixtyDriver.vendorID, let pid = match["idProduct"] as? Int else { return 0 }
    return pid == usb.model.pid || (usb.model.altPID != 0 && pid == usb.model.altPID) ? Standin.service : 0
}
func IORegistryEntryCreateCFProperty(_ entry: io_registry_entry_t, _ key: CFString?, _ allocator: CFAllocator?,
                                     _ options: IOOptionBits) -> Unmanaged<CFTypeRef>? {
    guard entry == Standin.service, key as String? == "bcdDevice" else { return nil }
    return Unmanaged.passRetained((Standin.onUSB?.bcd ?? 0x0100) as CFNumber)
}
@discardableResult
func IOObjectRelease(_ object: io_object_t) -> kern_return_t { KERN_SUCCESS }

@main
enum ControlPanelTest {
    @MainActor static func main() {
        _ = NSApplication.shared; NSApp.setActivationPolicy(.prohibited)   // the meters look for the app's windows
        setvbuf(stdout, nil, _IOLBF, 0)
        var failed = 0
        func check(_ what: String, _ got: String, _ want: String) {
            print("\(got == want ? "PASS" : "FAIL")  \(what): \(got)\(got == want ? "" : ", wanted \(want)")"); if got != want { failed += 1 }
        }
        // The input safety offset menu on a USB 2 controller, where the driver chooses 6 ms: the same before a stream has judged
        // the early read (0) as after (3), and after a setting of 2 ms.
        func menu(_ setting: Int, _ early: UInt32, auto: Int = 6000) -> String {
            let i = MixerState.InputHealth(safetyUs: setting, safetyAutoUs: auto, earlyRead: early, hubs: 0, dropouts: 0, lost: 0, lostAt: nil)
            return PanelView.safetyChoices(i).map { PanelView.ms($0) + PanelView.safetyNote($0, i) }.joined(separator: ", ")
        }
        let ehci = "0.5 ms (not recommended), 1 ms (not recommended), 1.5 ms (not recommended), 2 ms (not recommended), 3 ms (not recommended), 4 ms (not recommended), 6 ms (default), 8 ms"
        check("the offsets offered on a USB 2 controller, not judged yet", menu(6000, 0), ehci)
        check("  once a stream has judged it", menu(6000, 3), ehci)
        check("  after a setting of 2 ms", menu(2000, 0), ehci)
        check("on any other controller", menu(1500, 1, auto: 1500),
              "0.5 ms (not recommended), 1 ms (not recommended), 1.5 ms (default), 2 ms, 3 ms, 4 ms, 8 ms")
        let older = MixerState.InputHealth(safetyUs: 1500, safetyAutoUs: 0, earlyRead: 1, hubs: 1, dropouts: 0, lost: 0, lostAt: nil)
        check("from a driver too old to say: 1.5 ms is the default", PanelView.safetyNote(1500, older), " (default)")
        // What it warns of, for the Sixty-Four the stand-in driver lists, with the input health given in place of its status's.
        let m = PanelModel()
        func warned(safety: Int, auto: Int, early: UInt32, dropouts: UInt64 = 0, lost: Int = 0, at: Date? = nil) -> String {
            guard case .connected(var mixer) = m.state else { return "no mixer" }
            mixer.input = MixerState.InputHealth(safetyUs: safety, safetyAutoUs: auto, earlyRead: early, hubs: 0, dropouts: dropouts,
                                                 lost: lost, lostAt: at)
            return PanelView.warnings(mixer).joined(separator: " | ")
        }
        // The input safety offset against the early read. Where it doesn't work, under 8 ms; where it isn't possible (USB 2),
        // under the driver's own offset, a setting kept from an older version, say; at the driver's own, nothing.
        check("the early read not working, at 1.5 ms", warned(safety: 1500, auto: 1500, early: 2),
              "Input can't be read early on this Mac, so it can drop out at 1.5 ms. Set the input safety offset to 8 ms.")
        check("on USB 2, a setting of 1.5 ms", warned(safety: 1500, auto: 6000, early: 3),
              "Input can't be read early on this Mac's USB, so it can drop out at 1.5 ms. Set the input safety offset to 6 ms (default).")
        check("  and at the driver's 6 ms", warned(safety: 6000, auto: 6000, early: 3), "")
        // What it says about the input: lost input instead of the dropouts it also caused; dropouts alone; nothing.
        func said(_ lost: Int, _ dropouts: UInt64, at: Date? = nil) -> String {
            warned(safety: 1500, auto: 1500, early: 1, dropouts: dropouts, lost: lost, at: at)
        }
        check("input lost 3 times, and dropouts", said(3, 40),
              "The Mac missed input from the Sixty-Four 3 times since it was connected. Each time the Sixty-Four's input was silent for a moment. If it keeps happening, quit other apps, then try another USB port.")
        check("input lost once, with its time", String(said(1, 0, at: Date()).prefix(82)),
              "The Mac missed input from the Sixty-Four once since it was connected, last at \(Date().formatted(date: .omitted, time: .shortened).prefix(4))")
        check("dropouts only", String(said(0, 2).prefix(51)), "Input dropped out 2 times since the Sixty-Four was ")
        check("neither", said(0, 0), "")
        // The window is told only of a change: refreshing a mixer that hasn't changed tells it nothing, and a change does.
        var told = 0
        let watcher = m.objectWillChange.sink { _ in told += 1 }
        m.refresh(); m.refresh(); m.refresh()
        check("three refreshes of a mixer that hasn't changed: the window told", "\(told)", "0")
        Standin.streaming = false; m.refresh()
        check("  and of one that has", told > 0 ? "told" : "not told", "told")
        Standin.streaming = true; m.refresh()
        watcher.cancel()
        // Climbing input counts: the window is told when a warning first shows, then not again for 5 s, however often they
        // change; with no wait, at the next change.
        told = 0
        let counted = m.objectWillChange.sink { _ in told += 1 }
        for _ in 0..<10 { Standin.dropouts += 7; m.refresh() }
        check("ten refreshes with dropouts climbing: the window told", "\(told)", "1")
        Standin.lost = 3; m.refresh()
        check("  input lost too, within 5 s of that: not yet", "\(told)", "1")
        PanelModel.countsEveryForTest = 0
        Standin.dropouts += 7; m.refresh()
        check("  and with no wait, at the next change", "\(told)", "2")
        // With the lost-input warning shown, dropouts climbing change nothing on screen.
        told = 0
        for _ in 0..<10 { Standin.dropouts += 7; m.refresh() }
        check("  with input lost shown, dropouts climbing: the window told", "\(told)", "0")
        counted.cancel(); Standin.dropouts = 0; Standin.lost = 0; PanelModel.countsEveryForTest = nil; m.refresh()
        // The meters: 20 times a second, falling 180 dB a second.
        check("meter updates a second, and their fall", "\(MeterModel.ticksPerSecond) \(Float(MeterModel.ticksPerSecond) * MeterModel.fallDbPerTick)", "20.0 180.0")
        // The picture of a meter, read along its middle: green up to -12 dB, yellow up to -3 dB, red above, and the track beyond
        // the level. On 200 pixels, -12 dB is at 132 and -3 dB at 182; -1 dB reaches 194 and -20 dB 95.
        func meterPicture(_ db: Float, at xs: [Int]) -> String {
            let v = MeterBar(frame: NSRect(x: 0, y: 0, width: 200, height: 6))
            v.layout(); v.show(db)
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 6, bitsPerSample: 8, samplesPerPixel: 4,
                                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext, let root = v.layer else { return "no picture" }
            root.render(in: ctx)
            return xs.map { x -> String in
                guard let c = rep.colorAt(x: x, y: 3)?.usingColorSpace(.deviceRGB) else { return "?" }
                let (r, g, b) = (c.redComponent, c.greenComponent, c.blueComponent)
                if r > 0.7 && g > 0.6 && b < 0.4 { return "yellow" }
                if r > 0.7 && g < 0.5 { return "red" }
                if g > 0.6 && r < 0.5 { return "green" }
                return "track"
            }.joined(separator: " ")
        }
        check("a meter at -1 dB, at 30, 120, 150, 188 and 199 pixels", meterPicture(-1, at: [30, 120, 150, 188, 199]),
              "green green yellow red track")
        check("  and at -20 dB, at 30, 80, 110 and 150", meterPicture(-20, at: [30, 80, 110, 150]), "green green track track")
        check("  and silent (the floor), at 0, 1 and 100", meterPicture(MeterModel.meterFloorDb, at: [0, 1, 100]), "track track track")
        check("meter widths at -64, -40, -32, -18.75, -12, -3 and 0 dB (the SL drivers' volume slider's curve)",
              ([-64, -40, -32, -18.75, -12, -3, 0] as [Float]).map { String(format: "%.2f", MeterBar.fraction($0)) }.joined(separator: " "),
              "0.00 0.14 0.25 0.50 0.66 0.91 1.00")
        // What a meter tick costs: a Sixty-Four's 22 meters in a window on screen, transparent and out of sight, as the app
        // hosts them; 100 new levels, each drawn; the CPU time they took, printed. Through SwiftUI, the SL 2's 8 took 77 to 99 ms of
        // CPU on an Apple silicon Mac, about 10 ms a meter, and 14 to 18 drawn this way, about 2. These 22 took 32 to 49 here, with
        // other builds running; through SwiftUI they would take about 220. The check is under 100: well clear of either.
        let meters = MeterModel()
        meters.levels = Array(repeating: MeterModel.meterFloorDb, count: 22)
        let host = NSHostingView(rootView: VStack(spacing: 3) { ForEach(0..<22, id: \.self) { LevelMeter(meters: meters, channel: $0).frame(width: 200, height: 6) } }.padding())
        let shown = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: host.fittingSize.width, height: host.fittingSize.height),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        shown.alphaValue = 0; shown.contentView = host; shown.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        func cpu() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
        // The least of three rounds: on an Apple silicon Mac a round on the efficiency cores takes about twice the CPU time of
        // one on the performance cores (the SL 4's test read about 35 or about 65 ms at random), which says nothing about the drawing.
        var rounds: [Double] = []
        for _ in 0..<3 {
            let t0 = cpu()
            for i in 0..<100 {
                meters.levels = (0..<22).map { Float(-50 + (i * 7 + $0 * 5) % 50) }
                RunLoop.main.run(until: Date()); shown.displayIfNeeded()
            }
            rounds.append((cpu() - t0) * 1000)
        }
        let spent = rounds.min()!
        print(String(format: "      100 meter ticks drawn: %.0f ms of CPU (the least of %@)", spent, rounds.map { String(format: "%.0f", $0) }.joined(separator: ", ")))
        let bar = MeterBar(frame: NSRect(x: 0, y: 0, width: 200, height: 6))
        meters.attach(bar, channel: 3)
        meters.levels[3] = -18.75
        check("a meter at -18.75 dB covers half its width", String(format: "%.2f", bar.fraction), "0.50")
        // A level that stays within a pixel (-18.8 dB is 99.76 of 200 pixels and -18.7 dB 100.2, which round to 100, as -18.75
        // does) changes no layer; one that moves more, does.
        let before = bar.commits
        for d: Float in [-18.8, -18.7, -18.8, -18.75] { meters.levels[3] = d }
        check("a meter that moves under a pixel: its layers changed", "\(bar.commits - before)", "0")
        meters.levels[3] = -20
        check("  and one that moves more: changed", "\(bar.commits - before)", "1")
        check("100 meter ticks cost under 100 ms of CPU here", spent < 100 ? "yes" : String(format: "no, %.0f ms", spent), "yes")
        shown.orderOut(nil)
        // The Sound Settings link: System Settings' Sound pane from macOS 13, System Preferences' on macOS 12.
        let pane: String
        if #available(macOS 13, *) { pane = "x-apple.systempreferences:com.apple.Sound-Settings.extension" } else { pane = "x-apple.systempreferences:com.apple.preference.sound" }
        check("the Sound Settings link on this macOS", SixtyDriver.soundSettings?.absoluteString ?? "none", pane)
        // The macOS 12 views (Legacy), which a newer Mac doesn't otherwise run: System Preferences' Sound pane, and the window
        // drawn with its own layout (the sections a plain stack, each row an HStack), as tall as the macOS 13 one or taller.
        let drawn13 = render()
        Legacy.views = true
        check("macOS 12: the Sound pane's link", SixtyDriver.soundSettings?.absoluteString ?? "none", "x-apple.systempreferences:com.apple.preference.sound")
        let drawn12 = render()
        check("macOS 12: the window drawn with its own layout",
              drawn12.map { $0.pixelsWide > 200 && $0.pixelsHigh > 200 && $0.pixelsHigh != drawn13?.pixelsHigh ? "drawn" : "\($0.pixelsWide) x \($0.pixelsHigh)" } ?? "not drawn", "drawn")
        // On macOS 12 the meters line up in one column, as the form lays them out from macOS 13: every pair's meter starts
        // at the same x, in both directions. (A plain row lets each meter start where its pair's name ends.)
        let starts = meterStarts()
        check("macOS 12: every meter starts at the same x",
              starts.isEmpty ? "no meters" : Set(starts).count == 1 ? "yes" : "no, at \(Array(Set(starts)).sorted().map { Int($0) })", "yes")
        Legacy.views = false
        // With no device from the driver: why not, from whether its plug-in is loaded and what is on USB; with one, the model
        // its device's UID names, in its firmware updater if its status says so.
        let two = SixtyDriver.model(pid: 0x0009)!
        let states: [(String, Bool, Model?, (Model, Int)?, Bool, String)] = [
            ("the driver not loaded, no mixer on USB", false, nil, nil, false, "driverMissing(none)"),
            ("the driver not loaded, a Sixty-Two on USB", false, nil, (two, 0x0100), false, "driverMissing(Sixty-Two)"),
            ("the driver loaded, a Sixty-Two on USB it doesn't list", true, nil, (two, 0x0100), false, "unlisted(Sixty-Two)"),
            ("  in its firmware updater", true, nil, (two, 0x9900), false, "bootloader(Sixty-Two)"),
            ("the driver loaded, no mixer", true, nil, nil, false, "noMixer"),
            ("a Sixty-Two listed, its status in the updater", true, two, nil, true, "bootloader(Sixty-Two)"),
        ]
        for (what, loaded, listed, usb, boot, want) in states {
            (Standin.loaded, Standin.listed, Standin.onUSB, Standin.bootMode) = (loaded, listed, usb, boot)
            check(what, named(PanelModel().state), want)
        }
        // Each model listed: shown as connected, with its MIDI settings where it has some (the Sixty-One's and Sixty-Eight's
        // channels, the Sixty-Two's and Sixty-Four's beat clock).
        (Standin.loaded, Standin.onUSB, Standin.bootMode) = (true, nil, false)
        for model in SixtyDriver.models {
            Standin.listed = model
            check("a \(model.name) listed", named(PanelModel().state), "connected(\(model.name), MIDI settings)")
        }
        Standin.listed = SixtyDriver.model(pid: 0x0017)
        print("controlpaneltest: \(failed == 0 ? "PASS" : "FAIL")"); exit(failed == 0 ? 0 : 1)
    }
    /// The state, as the checks name it: its case and its model.
    static func named(_ state: PanelState) -> String {
        switch state {
        case .driverMissing(let m): return "driverMissing(\(m?.name ?? "none"))"
        case .noMixer: return "noMixer"
        case .unlisted(let m): return "unlisted(\(m.name))"
        case .bootloader(let m): return "bootloader(\(m.name))"
        case .connected(let mixer): return "connected(\(mixer.model.name), \(mixer.midi == nil ? "no MIDI settings" : "MIDI settings"))"
        }
    }
    /// The window's content as the app shows the stand-in's mixer, laid out in a window that isn't shown. The model's own refresh
    /// doesn't run meanwhile (no run loop), so it stays as its first.
    @MainActor static func laidOut() -> NSView {
        let model = PanelModel()
        let view = NSHostingView(rootView: PanelView(model: model).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Sixty Control Panel"; window.contentView = view; window.setContentSize(view.fittingSize); view.layoutSubtreeIfNeeded()
        return view
    }
    /// Where each meter starts in the window: its bar's left edge, rounded to a point.
    @MainActor static func meterStarts() -> [CGFloat] {
        var starts: [CGFloat] = []
        func walk(_ v: NSView) {
            if v is MeterBar { starts.append(v.convert(v.bounds, to: nil).minX.rounded()) }
            v.subviews.forEach(walk)
        }
        walk(laidOut())
        return starts
    }
    /// The window's content, drawn without showing it.
    @MainActor static func render() -> NSBitmapImageRep? {
        let view = laidOut()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }
}
