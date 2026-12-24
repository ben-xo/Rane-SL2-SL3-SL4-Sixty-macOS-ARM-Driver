// SixtyControlPanel.swift — "Sixty Control Panel", a small app to see the state of a Rane Sixty-series
// mixer (Sixty-One, Sixty-Two, Sixty-Four or Sixty-Eight): the attached model, its firmware and the
// driver's versions, which of its USB ports this Mac is on and whether a computer is on the other, latency
// and the input safety offset, the level of each of the model's input and output channels, and the MIDI
// channel and beat-clock settings the model has. It talks to the SixtyDevice HAL plug-in through
// CoreAudio, as sixtypanel does:
//   'sixs'  the driver's status (RaneStatusPacket, plugin/RaneStatus.h)
//   'sixq'  the mixer's unsolicited reports queued for this app (64 bytes each, oldest first)
//   'sixm'  the peak level of each input and output channel since the last read
//   'sixi'  the input safety offset setting, in microseconds (set with nothing streaming)
//   'sixc'  the model's MIDI settings: read a SixtyMidiSettingsBlock, write a SixtyMidiSettingsWrite naming
//           the one field that changes (plugin/SixtyMidiSettings.h)
// What tells the models apart (titles, product IDs, channel names, USB ports, the settings it has) and the driver's vendor ID
// and device UIDs come from plugin/SixtyModels.h, through SixtyControlPanel-Bridging.h. The mixers run at 48 kHz only, have
// no thru, and have their own faders and master level, so the panel has no rate control, no thru switches and no volume.
// Built by tools/controlpanel/build-app.sh (make controlpanel).

import AppKit
import CoreAudio
import IOKit
import SwiftUI

// MARK: - The driver, through CoreAudio

/// The macOS 12 views on any macOS: set only by controlpaneltest, which runs on a newer Mac, so that it draws them too.
enum Legacy { static var views = false }

/// One Sixty-series model, from the driver's model table (plugin/SixtyModels.h).
struct BoxModel: Equatable {
    let pid: Int
    let altPID: Int              // the product ID after HID 0x1A; 0 if the model has none
    let name: String             // "Sixty-Two": its title
    let uid: String              // "sixty-two": the model's part of the driver's device UID
    let outNames: [String]       // its channels to the mixer, in order
    let inNames: [String]        // and from it
    let usbPorts: Int            // 1 (A only) or 2 (A and B)
    let latestFirmware: [Int]    // [major, minor]: the firmware in Rane's last driver for the model
    let offersChannels: Bool     // its MIDI channels can be set (SIXTY_OFFERS_MIDI_CHANNELS)
    let offersBeatClock: Bool    // its beat clock is switched each way (SIXTY_OFFERS_BEAT_CLOCK)

    init(_ m: RaneModel) {
        pid = Int(m.pid)
        altPID = Int(m.alt_pid)
        uid = String(cString: m.uid)
        name = String(cString: m.title)
        outNames = (0..<Int(m.nch_out)).map { String(cString: m.out_names[$0]!) }
        inNames = (0..<Int(m.nch_in)).map { String(cString: m.in_names[$0]!) }
        usbPorts = Int(m.usb_ports)
        latestFirmware = [Int(m.fw_maj), Int(m.fw_min)]
        offersChannels = Int(m.offers) & SIXTY_OFFERS_MIDI_CHANNELS != 0
        offersBeatClock = Int(m.offers) & SIXTY_OFFERS_BEAT_CLOCK != 0
    }
}

enum Driver {
    /// The driver's device for a model has the UID SIXTY_DEVICE_UID_PREFIX and the model's uid (plugin/SixtyModels.h).
    static let deviceUIDPrefix = String(cString: kDeviceUIDPrefix)
    static let pluginBundleID = "io.github.ben-xo.sixtydevice"
    static let driverBundlePath = "/Library/Audio/Plug-Ins/HAL/SixtyDevice.driver"

    static let vendorID = Int(SIXTY_VID)
    /// bcdDevice of a mixer in its firmware updater.
    static let bcdUpdater = 0x9900

    /// Every model the driver knows, in the order of its table.
    static let models: [BoxModel] = (0..<rane_model_count()).compactMap { rane_model_at($0).map { BoxModel($0.pointee) } }

    /// The model with this product ID (or alternate product ID), if any.
    static func model(pid: Int) -> BoxModel? {
        models.first { $0.pid == pid || ($0.altPID != 0 && $0.altPID == pid) }
    }

    // The mixer's unsolicited reports ('sixq'), as it sends them: 64 bytes each, [0] the report.
    static let reportLength = 64
    static let reportOtherGone: UInt8 = 0x46      // [5] the other port's index: its computer disconnected
    static let reportOtherCame: UInt8 = 0x49      // [5] the other port's index: a computer connected there

    /// The prefix of the driver's custom properties: each is the prefix and one letter (kSixtyProp* in plugin/SixtyModels.h).
    static let propertyPrefix = "six"
    static func fourCC(_ s: String) -> AudioObjectPropertySelector {
        s.utf8.reduce(0) { $0 << 8 | AudioObjectPropertySelector($1) }
    }
    static let propStatus = fourCC(propertyPrefix + "s")
    static let propInSafety = fourCC(propertyPrefix + "i")
    static let propQueue = fourCC(propertyPrefix + "q")
    static let propMidiSettings = fourCC(propertyPrefix + "c")

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// The driver's CoreAudio device and its model: the driver lists one, for the attached mixer.
    static func device() -> (AudioObjectID, BoxModel)? {
        for model in models {
            var addr = address(kAudioHardwarePropertyTranslateUIDToDevice)
            var uid = (deviceUIDPrefix + model.uid) as CFString
            var dev = AudioObjectID(kAudioObjectUnknown)
            var size = UInt32(MemoryLayout<AudioObjectID>.size)
            let err = withUnsafePointer(to: &uid) {
                AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                           UInt32(MemoryLayout<CFString>.size), $0, &size, &dev)
            }
            if err == noErr && dev != kAudioObjectUnknown { return (dev, model) }
        }
        return nil
    }

    /// The SixtyDevice plug-in is loaded in coreaudiod.
    static func pluginLoaded() -> Bool {
        var addr = address(kAudioHardwarePropertyTranslateBundleIDToPlugIn)
        var bundle = pluginBundleID as CFString
        var plugin = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let err = withUnsafePointer(to: &bundle) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                       UInt32(MemoryLayout<CFString>.size), $0, &size, &plugin)
        }
        return err == noErr && plugin != kAudioObjectUnknown
    }

    /// A Sixty-series mixer in the USB registry (with or without the driver), under its product ID or its
    /// alternate one, and whether it is in its firmware updater. Only the registry is read: nothing is
    /// opened.
    static func mixerOnUSB() -> (model: BoxModel, updater: Bool)? {
        for model in models {
            for pid in [model.pid, model.altPID] where pid != 0 {
                guard let match = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary? else { return nil }
                match["idVendor"] = vendorID
                match["idProduct"] = pid
                let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
                guard service != 0 else { continue }
                defer { IOObjectRelease(service) }
                let bcd = IORegistryEntryCreateCFProperty(service, "bcdDevice" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? Int
                return (model, bcd == bcdUpdater)
            }
        }
        return nil
    }

    /// The installed driver's version, from its bundle.
    static func driverVersion() -> String? {
        Bundle(path: driverBundlePath)?.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    /// The driver's status packet; a shorter packet (an older driver) is zero-filled.
    static func status(_ dev: AudioObjectID) -> RaneStatusPacket? {
        var addr = address(propStatus)
        var data: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &data) == noErr,
              let cf = data?.takeRetainedValue() else { return nil }
        var packet = RaneStatusPacket()
        let bytes = cf as Data
        _ = withUnsafeMutableBytes(of: &packet) { dst in
            bytes.copyBytes(to: dst.bindMemory(to: UInt8.self), count: min(bytes.count, dst.count))
        }
        return packet
    }

    /// The mixer's reports queued for this app since its last read, oldest first. Reading registers the app as a reader with
    /// the driver, which then keeps its reports for it.
    static func reports(_ dev: AudioObjectID) -> [[UInt8]] {
        var addr = address(propQueue)
        var data: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &data) == noErr,
              let bytes = data?.takeRetainedValue() as Data? else { return [] }
        return stride(from: 0, to: bytes.count - reportLength + 1, by: reportLength).map {
            [UInt8](bytes[bytes.startIndex + $0 ..< bytes.startIndex + $0 + reportLength])
        }
    }

    static let propMeters = fourCC(propertyPrefix + "m")

    /// The peak level (0...1) of each input, then each output, since the last read: as many as the
    /// model has (`channels` in all). Reading keeps the driver measuring for another second; nil if the
    /// driver has no meters, or the count isn't the one asked for.
    static func meters(_ dev: AudioObjectID, channels: Int) -> [Float]? {
        var addr = address(propMeters)
        var data: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &data) == noErr,
              let cf = data?.takeRetainedValue() else { return nil }
        let bytes = cf as Data
        guard bytes.count == channels * MemoryLayout<Float32>.size else { return nil }
        var peaks = [Float32](repeating: 0, count: channels)
        _ = peaks.withUnsafeMutableBytes { bytes.copyBytes(to: $0) }
        return peaks
    }

    /// System Settings' Sound pane, where the mixer can be chosen as the input device. On macOS 12 it is System
    /// Preferences' Sound pane, which has another identifier.
    static var soundSettings: URL? {
        if #available(macOS 13, *), !Legacy.views { return URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") }
        return URL(string: "x-apple.systempreferences:com.apple.preference.sound")
    }
    /// Audio MIDI Setup, which shows the mixer's audio device (its channels and format) and its MIDI device.
    static let audioMIDISetup = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.audio.AudioMIDISetup")

    /// Set the input safety offset (microseconds). The driver takes it only with nothing streaming,
    /// then has CoreAudio set the device up again with it, which takes about half a second.
    @discardableResult
    static func setInputSafety(_ dev: AudioObjectID, _ us: Int) -> Bool {
        var addr = address(propInSafety)
        let number = us as CFNumber
        var ref = Unmanaged.passUnretained(number)   // the property's value is the CFNumberRef itself
        return withExtendedLifetime(number) {
            AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Unmanaged<CFNumber>>.size), &ref)
        } == noErr
    }

    /// The attached model's MIDI settings, or nil if the driver has none or they are another model's
    /// (a mixer of another model took its place since `pid` was read).
    static func midiSettings(_ dev: AudioObjectID, pid: Int) -> MidiSettings? {
        var addr = address(propMidiSettings)
        var data: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &data) == noErr,
              let bytes = data?.takeRetainedValue() as Data?, bytes.count == MemoryLayout<SixtyMidiSettingsBlock>.size else { return nil }
        var block = SixtyMidiSettingsBlock()
        _ = withUnsafeMutableBytes(of: &block) { bytes.copyBytes(to: $0) }
        guard Int(block.model_pid) == pid else { return nil }
        return MidiSettings(inChannel: Int(block.s.in_channel), outChannel: Int(block.s.out_channel),
                            clockSend: block.s.clock_send != 0, clockReceive: block.s.clock_receive != 0)
    }

    /// Change one of the model's MIDI settings: the driver changes only the field named
    /// (SIXTY_MIDI_FIELD_*), so a change made at the same time by another client isn't lost. False if
    /// the driver refused it (another model is attached now, or it has no such setting).
    @discardableResult
    static func setMidiSetting(_ dev: AudioObjectID, pid: Int, field: Int, _ value: Int) -> Bool {
        var s = SixtyMidiSettings()
        switch field {
        case SIXTY_MIDI_FIELD_IN_CHANNEL: s.in_channel = Int32(value)
        case SIXTY_MIDI_FIELD_OUT_CHANNEL: s.out_channel = Int32(value)
        case SIXTY_MIDI_FIELD_CLOCK_SEND: s.clock_send = Int32(value)
        default: s.clock_receive = Int32(value)
        }
        var write = SixtyMidiSettingsWrite(model_pid: UInt32(pid), fields: UInt32(field), s: s)
        let cf = withUnsafeBytes(of: &write) { Data($0) } as CFData
        var addr = address(propMidiSettings)
        var ref = Unmanaged.passUnretained(cf)   // the property's value is the CFDataRef itself
        return withExtendedLifetime(cf) {
            AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Unmanaged<CFData>>.size), &ref)
        } == noErr
    }

    static func uint32(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32 {
        var addr = address(selector, scope)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr ? value : 0
    }

    /// The latency the driver reports in one direction, in frames: device latency, safety offset
    /// and the stream's latency (what an app adds to its own buffer).
    static func latencyFrames(_ dev: AudioObjectID, _ scope: AudioObjectPropertyScope) -> UInt32 {
        var total = uint32(dev, kAudioDevicePropertyLatency, scope) + uint32(dev, kAudioDevicePropertySafetyOffset, scope)
        var addr = address(kAudioDevicePropertyStreams, scope)
        var stream = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &stream) == noErr, stream != kAudioObjectUnknown {
            total += uint32(stream, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal)
        }
        return total
    }
}

// MARK: - What the panel shows

/// The model's MIDI settings ('sixc'), as the panel shows them.
struct MidiSettings: Equatable {
    var inChannel: Int       // MIDI to the mixer: 1-16, or 0 = off
    var outChannel: Int      // MIDI from the mixer: 1-16, or 0 = off
    var clockSend: Bool      // beat clock passes from the mixer to the computer
    var clockReceive: Bool   // beat clock passes from the computer to the mixer
}

struct BoxState: Equatable {
    var model: BoxModel
    var streaming: Bool
    var sampleRate: Int      // the device's rate: 48 kHz, the mixers' only rate
    var firmware: String
    var firmwareOutdated: Bool   // older than the model's latestFirmware
    var serial: String
    var port: Int            // this Mac's USB port on the mixer: 1 = A, 2 = B, 0 = not known
    var otherPort: Int       // the other port: 1 = A, 2 = B, 0 = no computer there
    var fullSpeed: Bool      // connected at USB full speed, which carries no audio
    var outputLatencyMs: Double
    var inputLatencyMs: Double
    var input: InputHealth?  // nil from a driver too old to report it
    var midi: MidiSettings?  // nil if the driver has none for the model
    var simulated: Bool      // a debug driver's simulator stands in for the mixer (docs/SIMULATOR.md)
    var replay: Bool         // ... replaying a tester's results (sixtysim replay)
    struct InputHealth: Equatable {
        let safetyUs: Int        // the input safety offset (the setting, as CoreAudio is using it)
        let safetyAutoUs: Int    // what the driver chooses with no setting, for this USB controller; 0 from an older driver
        let earlyRead: UInt32    // 0 not judged yet, 1 working, 2 not working, 3 not possible on this Mac's USB controller
        let hubs: Int            // USB hubs between the mixer and the Mac
        let dropouts: UInt64     // IO cycles in which input wasn't captured in time, since the mixer
                                 // connected or the input safety offset changed
        let lost: Int            // times the Mac missed input from the mixer altogether, since it connected
        let lostAt: Date?        // the last of them
        /// These, with the counts of another.
        func withCounts(of o: InputHealth) -> InputHealth {
            InputHealth(safetyUs: safetyUs, safetyAutoUs: safetyAutoUs, earlyRead: earlyRead, hubs: hubs,
                        dropouts: o.dropouts, lost: o.lost, lostAt: o.lostAt)
        }
    }
}

enum PanelState: Equatable {
    case driverMissing(BoxModel?)  // the plug-in isn't loaded: nothing can reach the mixer (named if on USB)
    case noBox                     // no Sixty-series mixer attached
    case unlisted(BoxModel)        // attached, but the driver lists no device for it
    case bootloader(BoxModel)      // attached, but in its firmware updater: no audio
    case connected(BoxState)
}

/// A repeating timer on the main run loop in its common modes, so it keeps firing while a control is
/// being dragged (event tracking), which a timer in the default mode does not.
@MainActor
func repeatingTimer(every interval: TimeInterval, _ body: @escaping @MainActor () -> Void) -> Timer {
    let timer = Timer(timeInterval: interval, repeats: true) { _ in Task { @MainActor in body() } }
    RunLoop.main.add(timer, forMode: .common)
    return timer
}

/// A USB port's name, as printed on the mixer.
func portName(_ port: Int) -> String {
    port == 1 ? "A" : port == 2 ? "B" : "?"
}

/// A sample rate as the window shows it: "44.1 kHz", "48 kHz"; "—" if not known.
func rateName(_ hz: Int) -> String {
    hz == 0 ? "—" : hz % 1000 == 0 ? "\(hz / 1000) kHz" : String(format: "%.1f kHz", Double(hz) / 1000)
}

/// A window of the app can be seen: not hidden, minimised or covered. What only a person looking needs waits for it.
@MainActor
func windowVisible() -> Bool {
    NSApp.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) }
}

@MainActor
final class PanelModel: ObservableObject {
    /// What the window shows. refresh() sets them every half second; only a different value tells the window, which otherwise
    /// renders itself again each time [measured on the SL 2's panel: on a 2010 MacBook Air with macOS 12.7.6, the window's
    /// updates and layout took most of the panel's 39% of a core, 2026-12-17].
    var state: PanelState = .noBox { willSet { if newValue != state { objectWillChange.send() } } }
    var driverVersion: String? { willSet { if newValue != driverVersion { objectWillChange.send() } } }
    /// A short-lived message about something the user just tried or the mixer just reported (shown with
    /// the warnings).
    @Published var notice: String?
    private var noticeGeneration = 0
    /// The level meters, which read the device this model finds (outside SwiftUI: they draw alone).
    let meters = MeterModel()
    private var timer: Timer?
    private(set) var device: AudioObjectID?

    init() {
        meters.source = { [weak self] in
            guard let self, let dev = self.device, case .connected(let mixer) = self.state else { return nil }
            return (dev, mixer.model.inNames.count, mixer.model.outNames.count)
        }
        refresh()
        // The status changes from outside the app (other apps, the other port, plugging in): read it
        // twice a second.
        timer = repeatingTimer(every: 0.5) { [weak self] in self?.refresh() }
    }

    /// Show a notice for 5 s, or until the next one.
    private func show(_ text: String) {
        notice = text
        noticeGeneration += 1
        let generation = noticeGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if self.noticeGeneration == generation { self.notice = nil }
        }
    }

    /// Read the mixer's reports queued for this app and tell the user of those that change what the panel shows from outside
    /// it: a computer coming to the other USB port or going (only on a model with two).
    private func readReports(_ dev: AudioObjectID, _ model: BoxModel) {
        for report in Driver.reports(dev) {
            switch report[0] {
            case Driver.reportOtherCame:
                show("A computer connected to the \(model.name)'s other USB port (\(portName(Int(report[5]) + 1))).")
            case Driver.reportOtherGone:
                show("The computer on the \(model.name)'s other USB port (\(portName(Int(report[5]) + 1))) disconnected.")
            default:
                break
            }
        }
    }

    func refresh() {
        driverVersion = Driver.driverVersion()
        // No driver device: no mixer, a mixer the driver doesn't list, or no driver to list one.
        guard let found = Driver.device(), let s = Driver.status(found.0) else {
            device = nil
            let usb = Driver.mixerOnUSB()
            if !Driver.pluginLoaded() { state = .driverMissing(usb?.model); return }
            if let usb { state = usb.updater ? .bootloader(usb.model) : .unlisted(usb.model); return }
            state = .noBox
            return
        }
        let (dev, listed) = found
        device = dev
        // The model the driver says is attached; the one its device UID names if the status hasn't one.
        let model = Driver.model(pid: Int(s.model_pid)) ?? listed
        // The bundle's version can't tell a debug build (make install DEBUG=1 replaces only the
        // binary in it); the running driver says so in its status.
        if s.debug_build != 0, let version = driverVersion { driverVersion = version + " (debug build)" }
        if s.boot_mode != 0 { state = .bootloader(model); return }
        if s.connected == 0 { state = .noBox; return }
        if model.usbPorts > 1 { readReports(dev, model) }
        // Connected: collect what the panel shows.
        let rate = Double(s.sample_rate > 0 ? s.sample_rate : 48000)
        let serial = withUnsafeBytes(of: s.serial) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        let known = s.version_maj != 0 || s.version_min != 0
        state = holdingCounts(.connected(BoxState(
            model: model,
            streaming: s.streaming != 0,
            sampleRate: Int(s.sample_rate),
            firmware: known ? String(format: "%u.%02u", s.version_maj, s.version_min) : "—",
            firmwareOutdated: known && [Int(s.version_maj), Int(s.version_min)].lexicographicallyPrecedes(model.latestFirmware),
            serial: serial.isEmpty ? "—" : serial,
            port: Int(s.port_a),
            otherPort: Int(s.port_b),
            fullSpeed: s.usb_link == 1,
            outputLatencyMs: Double(Driver.latencyFrames(dev, kAudioObjectPropertyScopeOutput)) * 1000 / rate,
            inputLatencyMs: Double(Driver.latencyFrames(dev, kAudioObjectPropertyScopeInput)) * 1000 / rate,
            input: s.in_safety_us == 0 ? nil : BoxState.InputHealth(
                safetyUs: Int(s.in_safety_us), safetyAutoUs: Int(s.in_safety_auto_us), earlyRead: s.early_read,
                hubs: Int(s.hub_depth), dropouts: s.in_dropouts, lost: Int(s.in_lost),
                lostAt: s.in_lost_at == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(s.in_lost_at))),
            midi: Driver.midiSettings(dev, pid: model.pid),
            simulated: s.simulated != 0,
            replay: s.simulated == UInt32(RANE_SIMULATED_REPLAY))))
    }

    /// The input counts climb with every IO cycle input is late, many times a second under load. Each change would redraw
    /// the whole window [the SL 2's panel: a slider's redraw alone was about 25 ms of CPU on a 2010 MacBook Air with macOS
    /// 12.7.6, inferred from a sample, 2026-12-17]. So a state whose counts alone changed keeps the counts shown before, unless
    /// a warning's text would change, and then only countsEvery after the last time they were shown. A warning that wasn't
    /// there before shows at once.
    static let countsEvery: TimeInterval = 5
    static var countsEveryForTest: TimeInterval?   // the test's own wait, in place of countsEvery
    private var countsShown = Date.distantPast
    func holdingCounts(_ next: PanelState) -> PanelState {
        guard case .connected(var mixer) = next, case .connected(let shown) = state,
              let fresh = mixer.input, let before = shown.input else { return next }
        let held = fresh.withCounts(of: before)
        if held != before { return next }   // more than the counts changed
        let was = PanelView.warnings(shown), now = PanelView.warnings(mixer)
        if was == now { mixer.input = held; return .connected(mixer) }   // nothing on screen changes
        if !was.isEmpty && Date().timeIntervalSince(countsShown) < (Self.countsEveryForTest ?? Self.countsEvery) { mixer.input = held; return .connected(mixer) }
        countsShown = Date()
        return next
    }

    /// Change one MIDI setting (a SIXTY_MIDI_FIELD_*), then show the settings as the driver has them.
    func setMidiSetting(_ field: Int, _ value: Int, _ model: BoxModel) {
        guard let dev = device else { return }
        if !Driver.setMidiSetting(dev, pid: model.pid, field: field, value) {
            show("The MIDI setting wasn't changed: the driver refused it.")
        }
        refresh()
    }

    /// Change the input safety offset. CoreAudio sets the device up again with it (the window shows the
    /// mixer as gone for a moment).
    func setInputSafety(_ us: Int, _ model: BoxModel) {
        guard let dev = device else { return }
        // Refused if an app started using the mixer since the window last looked: say so, for a while.
        if !Driver.setInputSafety(dev, us) {
            show("The input safety offset wasn't changed: an app is using the \(model.name).")
            refresh()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.refresh() }
    }
}

/// The level meters: each of the model's input and output channels, read from the driver 20 times a second. They respond
/// fast (a new peak at once, falling the full range in a third of a second), so they show how promptly audio, a DVS record's
/// timecode for one, starts and stops.
///
/// Outside SwiftUI: a new level goes straight to the meters' layers (MeterBar), and the window is told nothing. Any change
/// SwiftUI is told of has it update and lay out the whole window, and on the SL 2's 2010 MacBook Air with macOS 12.7.6 that,
/// 20 times a second, was most of its panel's 39% of a core and WindowServer's 37% [measured, 2026-12-17]: CPU the
/// mixer's input needs. This panel has more meters still.
@MainActor
final class MeterModel {
    /// Peak level in dB (meterFloorDb...0) of each channel: the inputs, then the outputs. Setting it shows it.
    var levels: [Float] = [] {
        didSet { for b in bars { b.bar.value?.show(level(b.channel)) } }
    }
    /// The bottom of the meters: -64 dB, the scale of the other Rane drivers' meters, where it is also the bottom of the output
    /// volume's range, so one scale serves the four panels.
    static let meterFloorDb: Float = -64
    /// Each tick reads the driver: a round trip into its host process. 20 a second follows the music.
    static let ticksPerSecond = 20.0
    static let fallDbPerTick: Float = 9             // 180 dB a second
    private var timer: Timer?
    /// The meters on screen, each with its channel; a closed window's are gone.
    private var bars: [(bar: Weak<MeterBar>, channel: Int)] = []
    /// A channel's level, the floor for one the meters don't have (yet).
    func level(_ channel: Int) -> Float { channel < levels.count ? levels[channel] : Self.meterFloorDb }
    /// The device to read and the model's input and output channel counts, from PanelModel; nil with
    /// no mixer connected.
    var source: () -> (AudioObjectID, Int, Int)? = { nil }

    init() {
        timer = repeatingTimer(every: 1.0 / Self.ticksPerSecond) { [weak self] in self?.tick() }
    }

    /// A meter on screen shows channel's level from now on.
    func attach(_ bar: MeterBar, channel: Int) {
        bars.removeAll { $0.bar.value == nil || $0.bar.value === bar }
        bars.append((Weak(bar), channel))
        bar.show(level(channel))
    }

    private func tick() {
        // Read the driver only while the window can be seen: once nothing reads them, the driver stops
        // measuring (after a second), so a hidden or minimised panel costs nothing.
        guard windowVisible() else { return }
        guard let found = source() else { return }
        let (dev, nIn, nOut) = found
        let count = nIn + nOut
        // A new model (or the first): start every meter at the floor.
        if levels.count != count { levels = Array(repeating: Self.meterFloorDb, count: count) }
        let peaks = Driver.meters(dev, channels: count) ?? Array(repeating: 0, count: count)
        // A meter jumps up to a new peak and falls back fast, but not so fast that a short peak is gone
        // before it is drawn.
        let next = zip(levels, peaks).map { shown, peak in
            let db = peak > 0 ? max(20 * log10(peak), Self.meterFloorDb) : Self.meterFloorDb
            return max(db, shown - Self.fallDbPerTick)
        }
        // Only a change, so still meters aren't drawn again.
        if next != levels { levels = next }
    }
}

/// A reference that doesn't keep its object alive.
struct Weak<T: AnyObject> { weak var value: T?; init(_ v: T) { value = v } }

/// A horizontal level meter, from meterFloorDb to 0 dB on the volume slider's curve: green, then yellow from -12 dB, red from -3 dB,
/// as on a VU meter.
/// Core Animation layers: a track, and the bar, which clips three fixed segments laid out across the whole meter (one per
/// colour), so only the bar's width changes with the level (show), with no animation.
final class MeterBar: NSView {
    private let track = CALayer(), bar = CALayer()
    private let segments = MeterBar.zones.map { _ in CALayer() }
    private var db = MeterModel.meterFloorDb
    /// What the layers and the accessibility value last showed: a level that changes neither (under a pixel, the same whole
    /// dB) commits nothing, as each commit is drawn by the window [measured on the SL 2's panel: the layer updates were most
    /// of the meter timer's time on a 2010 MacBook Air with macOS 12.7.6, 2026-12-17].
    private var drawnWidth: CGFloat = -1, spokenDb = Int.min
    private(set) var commits = 0   // times the layers were changed, for the test
    var label = "Level"

    /// Each segment's colour and the level it starts at.
    static let zones: [(from: Float, color: Color)] = [(MeterModel.meterFloorDb, .green), (-12, .yellow), (-3, .red)]
    /// How much of the meter a level covers, 0...1: the volume slider's position for that level (CoreAudio's usual curve), as in
    /// the other Rane drivers' panels, whose volume slider it matches: a full-scale signal with their slider at a quarter reaches a
    /// quarter of the meter.
    static func fraction(_ db: Float) -> CGFloat {
        let x = max(0, min(1, CGFloat((db - MeterModel.meterFloorDb) / -MeterModel.meterFloorDb)))
        return x * x
    }
    var fraction: CGFloat { Self.fraction(db) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        bar.masksToBounds = true
        segments.forEach { bar.addSublayer($0) }
        layer?.addSublayer(track); layer?.addSublayer(bar)
        paint()
        setAccessibilityElement(true); setAccessibilityRole(.levelIndicator)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func show(_ db: Float) {
        self.db = db
        let width = (bounds.width * fraction).rounded()
        if width != drawnWidth {
            drawnWidth = width; commits += 1
            CATransaction.begin(); CATransaction.setDisableActions(true)
            bar.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
            bar.cornerRadius = min(bounds.height, width) / 2   // no rounding wider than the bar, nor a sliver for an empty one
            bar.isHidden = width < 1
            CATransaction.commit()
        }
        let whole = db <= MeterModel.meterFloorDb ? Int.min : Int(db.rounded())
        if whole != spokenDb {
            spokenDb = whole
            setAccessibilityLabel(label)
            setAccessibilityValue(whole == Int.min ? "silent" : "\(whole) dB")
        }
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        track.cornerRadius = bounds.height / 2
        track.frame = bounds
        // Each segment from its zone's level to the next zone's (the last to 0 dB), across the whole meter.
        for (i, segment) in segments.enumerated() {
            let to = i + 1 < Self.zones.count ? Self.fraction(Self.zones[i + 1].from) : 1
            let left = (bounds.width * Self.fraction(Self.zones[i].from)).rounded(), right = (bounds.width * to).rounded()
            segment.frame = CGRect(x: left, y: 0, width: right - left, height: bounds.height)   // edges rounded, so no gap between
        }
        CATransaction.commit()
        drawnWidth = -1   // a new size: draw the bar again
        show(db)
    }
    /// The colours follow light and dark mode.
    override func updateLayer() { paint() }
    private func paint() {
        track.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        for (segment, zone) in zip(segments, Self.zones) { segment.backgroundColor = NSColor(zone.color).cgColor }
    }
    override var wantsUpdateLayer: Bool { true }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}

/// A meter in the window: a MeterBar showing one channel of the meters.
struct LevelMeter: NSViewRepresentable {
    let meters: MeterModel
    let channel: Int
    var label = "Level"
    func makeNSView(context: Context) -> MeterBar {
        let bar = MeterBar(frame: .zero)
        bar.label = label
        meters.attach(bar, channel: channel)
        return bar
    }
    func updateNSView(_ bar: MeterBar, context: Context) { meters.attach(bar, channel: channel) }
}

/// A stereo pair's meter: one bar for its left channel, one for its right.
struct StereoMeter: View {
    let meters: MeterModel
    let left: Int, right: Int   // indexes into meters.levels
    var body: some View {
        VStack(spacing: 3) {
            ForEach([("L", left), ("R", right)], id: \.0) { side, channel in
                HStack(spacing: 6) {
                    Text(side).font(.caption2).foregroundStyle(.secondary).frame(width: 8)
                    LevelMeter(meters: meters, channel: channel, label: side == "L" ? "Left" : "Right").frame(height: 6)
                }
            }
        }
    }
}

/// The stereo pairs' meters of one direction, one row each, named from the model's channel names.
struct PairMeters: View {
    let meters: MeterModel
    let names: [String]   // the direction's channel names, in order
    let first: Int        // index into meters.levels of its first channel: 0 for inputs, after them outputs
    let labelWidth: CGFloat   // every pair's name this wide on macOS 12, so the meters line up (labelWidth(_:))
    var body: some View {
        ForEach(0..<names.count / 2, id: \.self) { pair in
            LabeledRow(Self.pairName(names, pair), labelWidth: labelWidth) {
                StereoMeter(meters: meters, left: first + 2 * pair, right: first + 2 * pair + 1)
            }
        }
    }

    /// The widest pair name of the directions given, in the window's text: on macOS 12 each name takes this width, so
    /// every meter starts at the same x, as the form lays them out from macOS 13.
    static func labelWidth(_ directions: [String]...) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let widths = directions.flatMap { names in (0..<names.count / 2).map { pairName(names, $0) } }
            .map { ($0 as NSString).size(withAttributes: [.font: font]).width }
        return ceil(widths.max() ?? 0) + 1
    }

    /// A pair's name from its left channel's, e.g. "Deck 1 In L" -> "Deck 1 (5/6)".
    static func pairName(_ names: [String], _ pair: Int) -> String {
        var base = names[2 * pair]
        for suffix in [" L", " In", " Out"] where base.hasSuffix(suffix) { base.removeLast(suffix.count) }
        return "\(base) (\(2 * pair + 1)/\(2 * pair + 2))"
    }
}

// MARK: - The window

/// A section of the window. On macOS 13 and later, a form's own section. On macOS 12, whose form has no grouped style
/// (it puts each section's labels in a column of their own, and its headers against the rows), drawn by hand: the
/// header, the rows in a box, and the footer.
struct PanelSection<Content: View, Header: View, Footer: View>: View {
    let content: Content, header: Header, footer: Footer
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content(); self.header = header(); self.footer = footer()
    }
    var body: some View {
        if #available(macOS 13, *), !Legacy.views {
            Section { content } header: { header } footer: { footer }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                header.font(.headline)
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) { content }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                footer.font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
extension PanelSection where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) { self.init(content: content, header: { EmptyView() }, footer: { EmptyView() }) }
}
extension PanelSection where Header == Text, Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) { self.init(content: content, header: { Text(title) }, footer: { EmptyView() }) }
}

/// A row with a switch at the trailing edge, as a grouped form draws a toggle; macOS 12 would draw a checkbox.
struct SwitchRow: View {
    let title: String
    let isOn: Binding<Bool>
    init(_ title: String, isOn: Binding<Bool>) { self.title = title; self.isOn = isOn }
    var body: some View {
        LabeledRow(title) { Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch) }
    }
}

/// A form row: a label, and its value or control at the trailing edge.
struct LabeledRow<Content: View>: View {
    let title: String
    let labelWidth: CGFloat?   // on macOS 12, the label this wide and the content in the rest; nil: the content at the end
    let content: Content
    init(_ title: String, labelWidth: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.labelWidth = labelWidth
        self.content = content()
    }
    var body: some View {
        // LabeledContent, which lays the row out in the form's style: macOS 13 and later. On macOS 12,
        // the label and the value in a row: the value at the end, or, with a label width, after a label that wide.
        if #available(macOS 13, *), !Legacy.views {
            LabeledContent { content } label: { Text(title) }
        } else if let labelWidth {
            HStack {
                Text(title).frame(width: labelWidth, alignment: .leading)
                content
            }
        } else {
            HStack {
                Text(title)
                Spacer()
                content
            }
        }
    }
}

extension LabeledRow where Content == Text {
    /// A row whose value is text.
    init(_ title: String, value: String) {
        self.init(title) { Text(value) }
    }
}

/// Says that no mixer is attached: a debug driver's simulator stands in for one (sixtysim, docs/SIMULATOR.md).
struct SimulatedBanner: View {
    let replay: Bool
    var body: some View {
        VStack(spacing: 2) {
            Text(replay ? "SIMULATED MIXER: REPLAY" : "SIMULATED MIXER").font(.title2.bold())
            Text(replay ? "No mixer is attached: a debug driver's simulator replays a tester's results (sixtysim replay). Nothing here was measured."
                        : "No mixer is attached: a debug driver's simulator stands in for one (sixtysim). Nothing here was measured.")
                .font(.callout)
        }
        .foregroundColor(.white)
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(Color.red)
    }
}

struct PanelView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        Group {
            switch model.state {
            case .driverMissing(let usb):
                Message(symbol: "exclamationmark.triangle", title: "Sixty-series driver not loaded",
                        text: (usb.map { "A \($0.name) is connected, but the driver isn't loaded. " } ?? "") +
                              "Install the Rane Sixty-series driver package, then open this app again.")
            case .noBox:
                Message(symbol: "cable.connector", title: "No Sixty-series mixer connected",
                        text: "Connect a Sixty-One, Sixty-Two, Sixty-Four or Sixty-Eight by USB.")
            case .unlisted(let mixer):
                Message(symbol: "exclamationmark.triangle", title: "The \(mixer.name) isn't ready",
                        text: "The \(mixer.name) is connected, but the driver has no device for it. Unplug it and plug it in again.")
            case .bootloader(let mixer):
                Message(symbol: "exclamationmark.triangle", title: "The \(mixer.name) is in its firmware updater",
                        text: "The mixer started in its firmware updater and passes no audio until its firmware is written again.")
            case .connected(let mixer):
                connected(mixer)
            }
        }
        // Every piece of text can be selected and copied (a version, a warning to paste into a report);
        // controls' own labels stay controls.
        .textSelection(.enabled)
    }

    /// One column of the connected view: a grouped form sized to its sections, so it never scrolls.
    private func column<Content: View>(@ViewBuilder _ sections: () -> Content) -> some View {
        Group {
            // The grouped form style, which puts the form in a scroll view, and turning that scrolling
            // off: macOS 13 and later. macOS 12's form has no grouped style, and lays sections out as
            // columns of labels: there the sections (PanelSection) are a plain stack.
            if #available(macOS 13, *), !Legacy.views {
                Form { sections() }
                    .formStyle(.grouped)
                    .scrollDisabled(true)
                    .scrollIndicators(.never)
            } else {
                VStack(alignment: .leading, spacing: 16) { sections() }
                    .padding()
            }
        }
        .frame(width: Self.columnWidth)
        .fixedSize(horizontal: false, vertical: true)
    }
    static let columnWidth: CGFloat = 440

    @ViewBuilder
    private func connected(_ mixer: BoxState) -> some View {
        VStack(spacing: 0) {
            if mixer.simulated { SimulatedBanner(replay: mixer.replay) }
            HStack(alignment: .top, spacing: 0) {
                column { mixerSections(mixer) }
                column { levelSections(mixer) }
            }
        }
    }

    /// The left column: the mixer, its USB ports, its audio settings and its MIDI settings.
    @ViewBuilder
    private func mixerSections(_ mixer: BoxState) -> some View {
        PanelSection("Rane \(mixer.model.name)") {
            LabeledRow("Status", value: mixer.streaming ? "Connected, streaming audio" : "Connected")
            // The firmware in red if it's older than the newest Rane released, with the newest version beside it.
            LabeledRow("Firmware") {
                if mixer.firmwareOutdated {
                    HStack {
                        Text(mixer.firmware).foregroundColor(.red)
                        Text(String(format: "(latest: %d.%02d)", mixer.model.latestFirmware[0], mixer.model.latestFirmware[1]))
                    }
                } else {
                    Text(mixer.firmware)
                }
            }
            LabeledRow("Serial number", value: mixer.serial)
            LabeledRow("Driver", value: model.driverVersion ?? "—")
            if let input = mixer.input {
                LabeledRow("USB", value: input.hubs == 0 ? "Connected directly" :
                                         input.hubs == 1 ? "Through 1 hub" : "Through \(input.hubs) hubs")
            }
        }
        // The USB ports: which one this Mac is on and whether a computer is on the other, on a model with more than one.
        if mixer.model.usbPorts > 1 {
            PanelSection {
                LabeledRow("This Mac", value: mixer.port == 0 ? "—" : "Port \(portName(mixer.port))")
                LabeledRow("Other port", value: mixer.otherPort == 0 ? "No computer" :
                                                "A computer is connected (port \(portName(mixer.otherPort)))")
            } header: {
                Text("USB ports")
            } footer: {
                Text("The \(mixer.model.name) takes two computers, on its USB ports A and B.")
                    .foregroundStyle(.secondary)
            }
        }
        PanelSection {
            LabeledRow("Sample rate", value: rateName(mixer.sampleRate))
            LabeledRow("Channels", value: "\(mixer.model.inNames.count) in, \(mixer.model.outNames.count) out")
            LabeledRow("Output latency", value: String(format: "%.1f ms", mixer.outputLatencyMs))
            LabeledRow("Input latency", value: String(format: "%.1f ms", mixer.inputLatencyMs))
            if let input = mixer.input {
                Picker("Input safety offset", selection: Binding(get: { input.safetyUs },
                                                                 set: { model.setInputSafety($0, mixer.model) })) {
                    ForEach(Self.safetyChoices(input), id: \.self) { us in
                        Text(Self.ms(us) + Self.safetyNote(us, input)).tag(us)
                    }
                }
                .disabled(mixer.streaming)
            }
        } header: {
            Text("Audio")
        } footer: {
            Text("The mixer runs at 48 kHz only. Its volume is set on the mixer, with its faders and master level: the driver adds none. Latency as the driver reports it, not counting each app's own buffer (in Serato DJ: USB Buffer Size). Raise the input safety offset if you hear gaps in the input.")
                .foregroundStyle(.secondary)
        }
        midiSection(mixer)
    }

    /// The MIDI settings the model has: its channels, its beat clock, or both. A Picker or Toggle sets
    /// one field each. The model table offers only the settings that change the model's MIDI: no channels
    /// on the Sixty-Two, whose MIDI keeps the channels the mixer sends on (plugin/SixtyModels.h).
    @ViewBuilder
    private func midiSection(_ mixer: BoxState) -> some View {
        let m = mixer.model
        if (m.offersChannels || m.offersBeatClock), let midi = mixer.midi {
            PanelSection {
                if m.offersChannels {
                    Picker("Channel from the mixer", selection: Binding(get: { midi.outChannel }, set: {
                        model.setMidiSetting(SIXTY_MIDI_FIELD_OUT_CHANNEL, $0, m) })) {
                        ForEach(Self.channelChoices(midi.outChannel), id: \.self) { Text(Self.channelName($0)).tag($0) }
                    }
                    Picker("Channel to the mixer", selection: Binding(get: { midi.inChannel }, set: {
                        model.setMidiSetting(SIXTY_MIDI_FIELD_IN_CHANNEL, $0, m) })) {
                        ForEach(Self.channelChoices(midi.inChannel), id: \.self) { Text(Self.channelName($0)).tag($0) }
                    }
                }
                if m.offersBeatClock {
                    SwitchRow("Beat clock to the computer", isOn: Binding(get: { midi.clockSend }, set: {
                        model.setMidiSetting(SIXTY_MIDI_FIELD_CLOCK_SEND, $0 ? 1 : 0, m) }))
                    SwitchRow("Beat clock from the computer", isOn: Binding(get: { midi.clockReceive }, set: {
                        model.setMidiSetting(SIXTY_MIDI_FIELD_CLOCK_RECEIVE, $0 ? 1 : 0, m) }))
                }
            } header: {
                Text("MIDI")
            } footer: {
                Text(Self.midiNote(m))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Off and channels 1-16, with the current setting among them (a value outside them is shown as set).
    static func channelChoices(_ setting: Int) -> [Int] {
        let choices = Array(0...16)
        return choices.contains(setting) ? choices : choices + [setting]
    }
    static func channelName(_ channel: Int) -> String {
        channel == 0 ? "Off" : "\(channel)"
    }
    /// What the model's settings do to its MIDI (docs/SIXTY-MIDI.md, "Per model").
    static func midiNote(_ m: BoxModel) -> String {
        var note = ""
        if m.offersChannels {
            note += "The mixer's MIDI messages reach the computer on the channel from the mixer; Off stops them. Off as the channel to the mixer stops the computer's MIDI reaching it. "
        }
        if m.offersBeatClock {
            note += "Beat clock (MIDI clock, start, stop and continue) passes only the ways switched on. "
        }
        return note + "The settings are kept by the driver, one set for each model."
    }

    /// What the driver chooses with nothing set, as its status says: more on a USB controller whose input can't be read early.
    /// An older driver doesn't say, and chose 1.5 ms everywhere.
    static func safetyDefault(_ input: BoxState.InputHealth) -> Int { input.safetyAutoUs > 0 ? input.safetyAutoUs : 1500 }
    /// The input safety offsets to choose from, with the current setting and the driver's own choice among them.
    static func safetyChoices(_ input: BoxState.InputHealth) -> [Int] {
        Set([500, 1000, 1500, 2000, 3000, 4000, 8000, input.safetyUs, safetyDefault(input)]).sorted()
    }
    /// Below the default, input can drop out under load.
    static func safetyNote(_ us: Int, _ input: BoxState.InputHealth) -> String {
        us == safetyDefault(input) ? " (default)" : us < safetyDefault(input) ? " (not recommended)" : ""
    }
    static func ms(_ us: Int) -> String {
        us % 1000 == 0 ? "\(us / 1000) ms" : String(format: "%.1f ms", Double(us) / 1000)
    }

    /// What the panel warns about: a full-speed USB connection, input the driver couldn't
    /// read early, and input that was lost, or else came late.
    static func warnings(_ mixer: BoxState) -> [String] {
        var w: [String] = []
        let name = mixer.model.name
        // At full speed the mixer can't carry audio.
        if mixer.fullSpeed {
            w.append("The \(name) is connected at USB full speed, which carries no audio. Connect it to a USB 2.0 (high-speed) port.")
        }
        guard let input = mixer.input else { return w }
        // Where the early read doesn't work, input can drop out below 8 ms (completion delivery).
        if input.earlyRead == 2 && input.safetyUs < 8000 {
            w.append("Input can't be read early on this Mac, so it can drop out at \(ms(input.safetyUs)). Set the input safety offset to 8 ms.")
        }
        // Where it isn't possible (a USB 2 controller), the driver's own offset allows for that; a setting under it (one kept
        // from an older version, say) doesn't.
        if input.earlyRead == 3 && input.safetyAutoUs > 0 && input.safetyUs < input.safetyAutoUs {
            w.append("Input can't be read early on this Mac's USB, so it can drop out at \(ms(input.safetyUs)). Set the input safety offset to \(ms(input.safetyAutoUs)) (default).")
        }
        // Input that never came: a longer offset can't help, and each loss also counts as many dropouts, so it is said
        // instead of them.
        if input.lost > 0 {
            let times = input.lost == 1 ? "once" : "\(input.lost) times"
            let at = input.lostAt.map { ", last at " + $0.formatted(date: .omitted, time: .shortened) } ?? ""
            w.append("The Mac missed input from the \(name) \(times) since it was connected\(at). Each time the \(name)'s input was silent for a moment. If it keeps happening, quit other apps, then try another USB port.")
        } else if input.dropouts > 0 {
            let times = input.dropouts == 1 ? "once" : "\(input.dropouts) times"
            w.append("Input dropped out \(times) since the \(name) was connected or the input safety offset changed. If you hear gaps in the input, raise the input safety offset.")
        }
        return w
    }

    /// The Outputs footer, with "Audio MIDI Setup" a link that opens it (plain text if it can't be found).
    private var outputsFooter: AttributedString {
        var text = AttributedString("The level of each channel the computer sends the mixer. ")
        var app = AttributedString("Audio MIDI Setup")
        if let url = Driver.audioMIDISetup { app.link = url }
        text.append(app)
        text.append(AttributedString(" shows its audio device and its MIDI device."))
        return text
    }

    /// Over the input meters while no app is using the mixer: nothing streams then, so there is nothing to
    /// measure. Says how to make them move, with "Sound Settings" a link to it.
    private func inputsIdleNote(_ name: String) -> AttributedString {
        var text = AttributedString("Choose the \(name) as your input device in ")
        var pane = AttributedString("Sound Settings")
        if let url = Driver.soundSettings { pane.link = url }
        text.append(pane)
        return text
    }

    /// The right column: any warnings, then the levels of the model's inputs and outputs.
    @ViewBuilder
    private func levelSections(_ mixer: BoxState) -> some View {
        let warnings = (model.notice.map { [$0] } ?? []) + Self.warnings(mixer)
        if !warnings.isEmpty {
            PanelSection {
                ForEach(warnings, id: \.self) { text in
                    Label(text, systemImage: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        PanelSection {
            // The meters as one block (a VStack, or the overlay would collapse the rows into one),
            // greyed out with a note over them while nothing streams.
            VStack(spacing: 12) {
                PairMeters(meters: model.meters, names: mixer.model.inNames, first: 0,
                           labelWidth: PairMeters.labelWidth(mixer.model.inNames, mixer.model.outNames))
            }
            .padding(.vertical, 4)
            .opacity(mixer.streaming ? 1 : 0.3)
            .overlay {
                if !mixer.streaming {
                    Text(inputsIdleNote(mixer.model.name))
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        } header: {
            Text("Inputs")
        } footer: {
            Text("The level of each channel from the mixer while an app is using the \(mixer.model.name), as its input or output device. With no app using it, nothing streams. Which signal each input carries is chosen on the mixer.")
                .foregroundStyle(.secondary)
        }
        PanelSection {
            PairMeters(meters: model.meters, names: mixer.model.outNames, first: mixer.model.inNames.count,
                       labelWidth: PairMeters.labelWidth(mixer.model.inNames, mixer.model.outNames))
        } header: {
            Text("Outputs")
        } footer: {
            Text(outputsFooter)
                .foregroundStyle(.secondary)
                // The link is the app's bundle: launch it (the default handler does nothing with an .app).
                .environment(\.openURL, OpenURLAction { url in
                    guard url.pathExtension == "app" else { return .systemAction }
                    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                    return .handled
                })
        }
    }
}

struct Message<Actions: View>: View {
    let symbol: String, title: String, text: String
    /// The text's width, where a view sets one to balance its lines; otherwise the column's.
    var textWidth: CGFloat? = nil
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(.secondary)
            Text(title).font(.title3).bold()
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .frame(maxWidth: textWidth)
            actions()
        }
        .padding(32)
        .frame(width: PanelView.columnWidth)
    }
}

extension Message where Actions == EmptyView {
    init(symbol: String, title: String, text: String) {
        self.init(symbol: symbol, title: title, text: text) { EmptyView() }
    }
}

// MARK: - The app

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Starts the app for the macOS it runs on. A scene can't be chosen by `#available` inside an app's body
/// on macOS 12, so there is one app for each.
@main
enum SixtyControlPanelMain {
    static func main() {
        // Window, a single window, sized to its content (windowResizability): macOS 13 and later.
        if #available(macOS 13, *) {
            SixtyControlPanelApp.main()
        } else {
            SixtyControlPanelApp12.main()
        }
    }
}

@available(macOS 13, *)
struct SixtyControlPanelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = PanelModel()

    var body: some Scene {
        Window("Sixty Control Panel", id: "main") {
            PanelView(model: model)
        }
        .windowResizability(.contentSize)
    }
}

/// On macOS 12: a window group with no New Window command, so the panel stays one window. Its window can
/// be made larger than the panel.
struct SixtyControlPanelApp12: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = PanelModel()

    var body: some Scene {
        WindowGroup("Sixty Control Panel") {
            PanelView(model: model)
        }
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
