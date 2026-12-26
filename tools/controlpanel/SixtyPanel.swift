// SixtyPanel.swift — the Rane Sixty-series' part of its Control Panel: what the mixers are (a BoxModel for each of the
// driver's models: the Sixty-One, Sixty-Two, Sixty-Four and Sixty-Eight) and their own section, the MIDI channel and
// beat-clock settings each model has. The rest of the app, the same in every Rane driver, is
// tools/controlpanel/RanePanel.swift.
// The MIDI settings are the driver's custom property 'sixc' (plugin/SixtyMidiSettings.h): read a SixtyMidiSettingsBlock,
// write a SixtyMidiSettingsWrite naming the one field that changes. The driver announces each change, so the panel reads
// them again then (BoxModel.ownProperty), whichever client made it.

import CoreAudio
import SwiftUI

/// From the driver's model rows (plugin/SixtyModels.h, through SixtyPanel-Bridging.h), with the driver's own names, which
/// tools/device.sh (APP_NAME, DRIVER_PATH, REPO) and the plug-in's Info.plist (its bundle ID) also hold, and the panel's wording.
/// controlpaneltest compares the result with what the driver serves (driver-facts.m).
let boxModels = (0..<rane_model_count()).map { i -> BoxModel in
    let row = rane_model_at(i).pointee
    let pid = Int(row.pid)
    return BoxModel(
        row, family: "Sixty",
        driverID: String(cString: kDriverID), pluginBundleID: "io.github.ben-xo.sixtydevice",
        driverBundlePath: "/Library/Audio/Plug-Ins/HAL/SixtyDevice.driver", propertyPrefix: "six",
        projectPage: URL(string: "https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver")!, vendorID: Int(SIXTY_VID),
        // In its firmware updater the mixer runs no firmware: it passes no audio until its firmware is written again.
        loaderTitle: "The \(String(cString: row.title)) is in its firmware updater",
        loaderText: "The mixer started in its firmware updater and passes no audio until its firmware is written again.",
        reportNotice: nil, readOwn: { Midi.read($0, pid: pid) }, ownProperty: "c")
}

/// The model's MIDI settings ('sixc'), as BoxState.own holds them: the channel to the mixer and from it (1-16, or 0 =
/// off), then the beat clock to the computer and from it (1 = passes, 0 = doesn't), at these indexes.
enum Midi {
    static let inChannel = 0, outChannel = 1, clockSend = 2, clockReceive = 3
    static var property: AudioObjectPropertySelector { Driver.fourCC(thisBox.propertyPrefix + "c") }

    /// The settings the shown model offers (SIXTY_OFFERS_*): its channels, its beat clock, or both.
    static var offers: Int { Int(rane_model_at(Boxes.current).pointee.offers) }
    static var offersChannels: Bool { offers & SIXTY_OFFERS_MIDI_CHANNELS != 0 }
    static var offersBeatClock: Bool { offers & SIXTY_OFFERS_BEAT_CLOCK != 0 }

    /// The model's settings, read from the driver; none ([]) if the driver has none, or has another model's (a mixer of
    /// another model took its place). The driver keeps them, not the mixer, so there is no mixer to fail to answer.
    static func read(_ dev: AudioObjectID, pid: Int) -> [Int]? {
        var addr = Driver.address(property)
        var data: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &data) == noErr,
            let bytes = data?.takeRetainedValue() as Data?, bytes.count == MemoryLayout<SixtyMidiSettingsBlock>.size
        else { return [] }
        var block = SixtyMidiSettingsBlock()
        _ = withUnsafeMutableBytes(of: &block) { bytes.copyBytes(to: $0) }
        guard Int(block.model_pid) == pid else { return [] }
        return [Int(block.s.in_channel), Int(block.s.out_channel), Int(block.s.clock_send), Int(block.s.clock_receive)]
    }

    /// Change one of the model's settings: the driver changes only the field named (SIXTY_MIDI_FIELD_*), so a change made
    /// at the same time by another client isn't lost. False if the driver refused it (another model is attached now, or it
    /// has no such setting).
    static func write(_ dev: AudioObjectID, pid: Int, field: Int, _ value: Int) -> Bool {
        var s = SixtyMidiSettings()
        switch field {
        case SIXTY_MIDI_FIELD_IN_CHANNEL: s.in_channel = Int32(value)
        case SIXTY_MIDI_FIELD_OUT_CHANNEL: s.out_channel = Int32(value)
        case SIXTY_MIDI_FIELD_CLOCK_SEND: s.clock_send = Int32(value)
        default: s.clock_receive = Int32(value)
        }
        var write = SixtyMidiSettingsWrite(model_pid: UInt32(pid), fields: UInt32(field), s: s)
        let cf = withUnsafeBytes(of: &write) { Data($0) } as CFData
        var addr = Driver.address(property)
        var ref = Unmanaged.passUnretained(cf)   // the property's value is the CFDataRef itself
        return withExtendedLifetime(cf) {
            AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Unmanaged<CFData>>.size), &ref)
        } == noErr
    }

    /// Off and channels 1-16, with the current setting among them (a value outside them is shown as set).
    static func channelChoices(_ setting: Int) -> [Int] {
        let choices = Array(0...16)
        return choices.contains(setting) ? choices : choices + [setting]
    }
    static func channelName(_ channel: Int) -> String {
        channel == 0 ? "Off" : "\(channel)"
    }
    /// What the model's settings do to its MIDI (docs/SIXTY-MIDI.md, "Per model"), where they are shown; then where the
    /// inputs' signals are chosen, on a model whose own menus choose them (sixty_inputs_set_on_mixer); "" if neither.
    static func note(settings: Bool) -> String {
        var note = ""
        if settings && offersChannels {
            note += "The mixer's MIDI messages reach the computer on the channel from the mixer; Off stops them. Off as the channel to the mixer stops the computer's MIDI reaching it. "
        }
        if settings && offersBeatClock {
            note += "Beat clock (MIDI clock, start, stop and continue) passes only the ways switched on. "
        }
        if settings { note += "The settings are kept by the driver, one set for each model. " }
        if sixty_inputs_set_on_mixer(rane_model_at(Boxes.current)) {
            note += "Which signal each input carries is chosen on the mixer."
        }
        return note.trimmingCharacters(in: .whitespaces)
    }
}

extension PanelModel {
    /// Change one of the model's MIDI settings (a SIXTY_MIDI_FIELD_*), then read them again and show them as the driver
    /// has them; say so if the driver refused it.
    func setMidi(_ field: Int, _ value: Int) {
        guard let dev = device else { return }
        if !Midi.write(dev, pid: thisBox.productIDs[0], field: field, value) {
            show("The MIDI setting wasn't changed: the driver refused it.")
        }
        readOwnAgain()
    }
}

extension PanelView {
    /// The Sixty's own section: the MIDI settings the model has, its channels, its beat clock, or both, each set by a menu
    /// or a switch that changes one field. The table offers only the settings that change the model's MIDI: no channels on
    /// the Sixty-Two, whose MIDI keeps the channels the mixer sends on (plugin/SixtyModels.h). Its footer says where the
    /// inputs' signals are chosen, on a model whose menus choose them, also while the driver has no settings for the model.
    @ViewBuilder
    func boxSections(_ box: BoxState) -> some View {
        let midi = box.own.flatMap { $0.count == 4 && (Midi.offersChannels || Midi.offersBeatClock) ? $0 : nil }
        PanelSection {
            if let midi {
                if Midi.offersChannels {
                    Picker(
                        "Channel from the mixer",
                        selection: Binding(
                            get: { midi[Midi.outChannel] },
                            set: {
                                model.setMidi(SIXTY_MIDI_FIELD_OUT_CHANNEL, $0)
                            })
                    ) {
                        ForEach(Midi.channelChoices(midi[Midi.outChannel]), id: \.self) { Text(Midi.channelName($0)).tag($0) }
                    }
                    Picker(
                        "Channel to the mixer",
                        selection: Binding(
                            get: { midi[Midi.inChannel] },
                            set: {
                                model.setMidi(SIXTY_MIDI_FIELD_IN_CHANNEL, $0)
                            })
                    ) {
                        ForEach(Midi.channelChoices(midi[Midi.inChannel]), id: \.self) { Text(Midi.channelName($0)).tag($0) }
                    }
                }
                if Midi.offersBeatClock {
                    SwitchRow(
                        "Beat clock to the computer",
                        isOn: Binding(
                            get: { midi[Midi.clockSend] != 0 },
                            set: {
                                model.setMidi(SIXTY_MIDI_FIELD_CLOCK_SEND, $0 ? 1 : 0)
                            }))
                    SwitchRow(
                        "Beat clock from the computer",
                        isOn: Binding(
                            get: { midi[Midi.clockReceive] != 0 },
                            set: {
                                model.setMidi(SIXTY_MIDI_FIELD_CLOCK_RECEIVE, $0 ? 1 : 0)
                            }))
                }
            } else {
                // No settings from the driver: one row saying so, as the panel shows a value it doesn't know, so that the
                // section isn't an empty box on macOS 12.
                LabeledRow("Settings", value: "—")
            }
        } header: {
            Text("MIDI")
        } footer: {
            let note = Midi.note(settings: midi != nil)
            if !note.isEmpty { Text(note).foregroundStyle(.secondary) }
        }
    }
}
