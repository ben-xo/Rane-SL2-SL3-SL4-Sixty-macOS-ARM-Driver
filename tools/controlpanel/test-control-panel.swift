// test-control-panel.swift: what the control panel decides by itself, with no mixer and no driver (make controlpaneltest).
// test-control-panel.sh builds it with the app's own source. Prints PASS or FAIL for each check, and exits 1 if any failed.
//   - the input safety offset menu: its default is what the driver says it chooses, the same before a stream has judged the
//     early read as after, and 1.5 ms from a driver too old to say;
//   - what it warns of about the input: the offset against the early read, where it doesn't work (under 8 ms) and where it isn't
//     possible (USB 2: under the driver's own offset), and nothing at the driver's own; lost input instead of the dropouts it
//     also caused, with the time of the last; dropouts alone; neither;
//   - the window is told only of a change: refreshing a state that hasn't changed tells it nothing; climbing input counts,
//     only as a warning first shows, then at most every 5 s;
//   - the meters: 20 updates a second, falling 180 dB a second; green to -12 dB, yellow to -3 dB, red above, along the meter;
//     drawn outside SwiftUI, a meter's bar covers its level's share of its width, a move under a pixel changes no layer, and 100 ticks of 22 meters cost under
//     100 ms of CPU;
//   - the Sound Settings link, for this macOS (the macOS 12 one only on macOS 12);
//   - the macOS 12 views (Legacy), which a newer Mac doesn't otherwise run: System Preferences' Sound pane, and a Sixty-Four's
//     window drawn with their own layout.

import AppKit
import Combine
import SwiftUI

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
        // What it warns of: the input safety offset against the early read. Where it doesn't work, under 8 ms; where it isn't
        // possible (USB 2), under the driver's own offset, a setting kept from an older version, say; at the driver's own, nothing.
        let four = SixtyDriver.model(pid: 0x0017)!
        func warned(safety: Int, auto: Int, early: UInt32, dropouts: UInt64 = 0, lost: Int = 0, at: Date? = nil) -> String {
            let m = MixerState(model: four, streaming: false, sampleRate: 48000, firmware: "1.11", firmwareOutdated: false, serial: "RH.01.00",
                               port: 1, otherPort: 0, fullSpeed: false, outputLatencyMs: 2, inputLatencyMs: 2,
                               input: MixerState.InputHealth(safetyUs: safety, safetyAutoUs: auto, earlyRead: early, hubs: 0, dropouts: dropouts,
                                                             lost: lost, lostAt: at),
                               midi: nil, simulated: false, replay: false)
            return PanelView.warnings(m).joined(separator: " | ")
        }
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
        // The window is told only of a change: refreshing a state that hasn't changed tells it nothing (here, no mixer and
        // whatever this Mac's driver is), and a change does.
        let m = PanelModel()
        var told = 0
        let watcher = m.objectWillChange.sink { _ in told += 1 }
        m.refresh(); told = 0
        m.refresh(); m.refresh(); m.refresh()
        check("three refreshes of a state that hasn't changed: the window told", "\(told)", "0")
        m.state = m.state == .noMixer ? .driverMissing(nil) : .noMixer
        check("  and of one that has", told > 0 ? "told" : "not told", "told")
        watcher.cancel()
        // Climbing input counts: the window is told when a warning first shows, then not again for 5 s, however often they
        // change; with no wait, at the next change. On a Sixty-Four, streaming, as the driver's status would give it.
        func connected(_ dropouts: UInt64, lost: Int = 0) -> PanelState {
            .connected(MixerState(model: four, streaming: true, sampleRate: 48000, firmware: "1.11", firmwareOutdated: false, serial: "RH.01.00",
                                  port: 1, otherPort: 0, fullSpeed: false, outputLatencyMs: 2, inputLatencyMs: 2,
                                  input: MixerState.InputHealth(safetyUs: 1500, safetyAutoUs: 1500, earlyRead: 1, hubs: 0, dropouts: dropouts,
                                                                lost: lost, lostAt: lost > 0 ? Date(timeIntervalSince1970: 1797500000) : nil),
                                  midi: nil, simulated: false, replay: false))
        }
        let c = PanelModel()
        c.state = connected(0)
        told = 0
        let counted = c.objectWillChange.sink { _ in told += 1 }
        for i in 1...10 { c.state = c.holdingCounts(connected(UInt64(7 * i))) }
        check("ten refreshes with dropouts climbing: the window told", "\(told)", "1")
        c.state = c.holdingCounts(connected(70, lost: 3))
        check("  input lost too, within 5 s of that: not yet", "\(told)", "1")
        PanelModel.countsEveryForTest = 0
        c.state = c.holdingCounts(connected(77, lost: 3))
        check("  and with no wait, at the next change", "\(told)", "2")
        // With the lost-input warning shown, dropouts climbing change nothing on screen.
        told = 0
        for i in 1...10 { c.state = c.holdingCounts(connected(UInt64(77 + 7 * i), lost: 3)) }
        check("  with input lost shown, dropouts climbing: the window told", "\(told)", "0")
        counted.cancel(); PanelModel.countsEveryForTest = nil
        // The meters: 20 times a second, falling 180 dB a second.
        check("meter updates a second, and their fall", "\(MeterModel.ticksPerSecond) \(Float(MeterModel.ticksPerSecond) * MeterModel.fallDbPerTick)", "20.0 180.0")
        // The picture of a meter, read along its middle: green up to -12 dB, yellow up to -3 dB, red above, and the track beyond
        // the level. On 200 pixels, -12 dB is at 160 and -3 dB at 190; -1 dB reaches 197 and -20 dB 133.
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
        check("a meter at -1 dB, at 30, 150, 175, 193 and 199 pixels", meterPicture(-1, at: [30, 150, 175, 193, 199]),
              "green green yellow red track")
        check("  and at -20 dB, at 30, 120, 140 and 175", meterPicture(-20, at: [30, 120, 140, 175]), "green green track track")
        check("meter widths at -60, -40, -30, -12, -3 and 0 dB",
              ([-60, -40, -30, -12, -3, 0] as [Float]).map { String(format: "%.2f", MeterBar.fraction($0)) }.joined(separator: " "),
              "0.00 0.33 0.50 0.80 0.95 1.00")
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
        meters.levels[3] = -30
        check("a meter at -30 dB covers half its width", String(format: "%.2f", bar.fraction), "0.50")
        // A level that stays within a pixel (-30.1 dB is 99.67 of 200 pixels, which rounds to 100, as -30 does) changes no layer;
        // one that moves more, does.
        let before = bar.commits
        for d: Float in [-30.1, -30.05, -30.1, -30.0] { meters.levels[3] = d }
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
        let drawn13 = render(connected(0))
        Legacy.views = true
        check("macOS 12: the Sound pane's link", SixtyDriver.soundSettings?.absoluteString ?? "none", "x-apple.systempreferences:com.apple.preference.sound")
        let drawn12 = render(connected(0))
        check("macOS 12: the window drawn with its own layout",
              drawn12.map { $0.pixelsWide > 200 && $0.pixelsHigh > 200 && $0.pixelsHigh != drawn13?.pixelsHigh ? "drawn" : "\($0.pixelsWide) x \($0.pixelsHigh)" } ?? "not drawn", "drawn")
        // On macOS 12 the meters line up in one column, as the form lays them out from macOS 13: every pair's meter starts
        // at the same x, in both directions. (A plain row lets each meter start where its pair's name ends.)
        let starts = meterStarts(connected(0))
        check("macOS 12: every meter starts at the same x",
              starts.isEmpty ? "no meters" : Set(starts).count == 1 ? "yes" : "no, at \(Array(Set(starts)).sorted().map { Int($0) })", "yes")
        Legacy.views = false
        print("controlpaneltest: \(failed == 0 ? "PASS" : "FAIL")"); exit(failed == 0 ? 0 : 1)
    }
    /// Where each meter starts, in the window, for a state: its bar's left edge, rounded to a point.
    @MainActor static func meterStarts(_ state: PanelState) -> [CGFloat] {
        let model = PanelModel(); model.state = state
        let view = NSHostingView(rootView: PanelView(model: model))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view; window.setContentSize(view.fittingSize); view.layoutSubtreeIfNeeded()
        var starts: [CGFloat] = []
        func walk(_ v: NSView) {
            if v is MeterBar { starts.append(v.convert(v.bounds, to: nil).minX.rounded()) }
            v.subviews.forEach(walk)
        }
        walk(view)
        return starts
    }
    /// The window's content for a state, drawn without showing it. The model's own refresh doesn't run meanwhile (no run loop),
    /// so the state stays the one given.
    @MainActor static func render(_ state: PanelState) -> NSBitmapImageRep? {
        let model = PanelModel(); model.state = state
        let view = NSHostingView(rootView: PanelView(model: model).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Sixty Control Panel"; window.contentView = view; window.setContentSize(view.fittingSize); view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }
}
