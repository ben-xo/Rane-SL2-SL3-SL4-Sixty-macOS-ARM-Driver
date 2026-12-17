// test-control-panel.swift: what the control panel decides by itself, with no mixer and no driver (make controlpaneltest).
// test-control-panel.sh builds it with the app's own source. Prints PASS or FAIL for each check, and exits 1 if any failed.
//   - the input safety offset menu: its default is what the driver says it chooses, the same before a stream has judged the
//     early read as after, and 1.5 ms from a driver too old to say;
//   - the window is told only of a change: refreshing a state that hasn't changed tells it nothing;
//   - the meters: 20 updates a second, falling 180 dB a second, one colour for the level;
//   - the Sound Settings link, for this macOS (the macOS 12 one only on macOS 12).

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
            let i = MixerState.InputHealth(safetyUs: setting, safetyAutoUs: auto, earlyRead: early, hubs: 0, dropouts: 0)
            return PanelView.safetyChoices(i).map { PanelView.ms($0) + PanelView.safetyNote($0, i) }.joined(separator: ", ")
        }
        let ehci = "0.5 ms (not recommended), 1 ms (not recommended), 1.5 ms (not recommended), 2 ms (not recommended), 3 ms (not recommended), 4 ms (not recommended), 6 ms (default), 8 ms"
        check("the offsets offered on a USB 2 controller, not judged yet", menu(6000, 0), ehci)
        check("  once a stream has judged it", menu(6000, 3), ehci)
        check("  after a setting of 2 ms", menu(2000, 0), ehci)
        check("on any other controller", menu(1500, 1, auto: 1500),
              "0.5 ms (not recommended), 1 ms (not recommended), 1.5 ms (default), 2 ms, 3 ms, 4 ms, 8 ms")
        let older = MixerState.InputHealth(safetyUs: 1500, safetyAutoUs: 0, earlyRead: 1, hubs: 1, dropouts: 0)
        check("from a driver too old to say: 1.5 ms is the default", PanelView.safetyNote(1500, older), " (default)")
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
        // The meters: 20 times a second, falling 180 dB a second, one colour for the level.
        check("meter updates a second, and their fall", "\(MeterModel.ticksPerSecond) \(Float(MeterModel.ticksPerSecond) * MeterModel.fallDbPerTick)", "20.0 180.0")
        check("meter colours at -20, -12, -3 and 0 dB", ([-20, -12, -3, 0] as [Float]).map { "\(LevelMeter.color($0))" }.joined(separator: " "), "green yellow red red")
        // The Sound Settings link: System Settings' Sound pane from macOS 13, System Preferences' on macOS 12.
        let pane: String
        if #available(macOS 13, *) { pane = "x-apple.systempreferences:com.apple.Sound-Settings.extension" } else { pane = "x-apple.systempreferences:com.apple.preference.sound" }
        check("the Sound Settings link on this macOS", SixtyDriver.soundSettings?.absoluteString ?? "none", pane)
        print("controlpaneltest: \(failed == 0 ? "PASS" : "FAIL")"); exit(failed == 0 ? 0 : 1)
    }
}
