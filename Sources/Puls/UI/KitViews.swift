import SwiftUI

extension InstrumentModel {
    /// A drum kit wears the pads' colour, a synth the synths'.
    var tint: Color { kit != nil ? Zone.pads.color : Zone.synth.color }
}

/// A second drum machine: an instrument that is a kit. Its sixteen drums, its kit, its grooves and its out.
struct KitBlock: View {
    let instrument: InstrumentModel
    /// Shown in the main instrument block, whose header turns to the other instruments.
    var pages = false
    @Environment(AppModel.self) private var app

    var body: some View {
        if let kit = instrument.kit {
            let onPads = app.pads.noteTarget == instrument.index && app.pads.mode == .notes
            Panel(instrument.name, .pads, trailing: AnyView(HStack(spacing: 6) {
                if pages { InstrumentPager(index: instrument.index) }
                KitMenu(kit: kit)
                OutPicker(out: instrument.out) { app.setOut(of: instrument.index, to: $0) }
            })) {
                VStack(spacing: 5) {
                    HStack(spacing: 4) {
                        Chip(text: onPads ? "PADS HERE" : "TAKE PADS", on: onPads, tint: Zone.pads.color) { app.pads.go(to: .instrument(instrument.index)) }
                            .fixedSize().spot("inst\(instrument.index).pads")
                            .help("Play this kit from the pads. ● then records it on its own track.")
                        KitGrooveMenu(kit: kit, small: true)
                        Spacer(minLength: 0)
                        if !kit.sound.isEmpty { Chip(text: "WINDOW") { app.plugins.openWindow(instrument.pluginSlot) }.fixedSize() }
                        Chip(text: "BIG ↗", tint: Zone.pads.color) { app.seq.page = .instrument(instrument.index); app.seq.open = true }.fixedSize()
                            .help("Its steps, a row for each drum: opens the sequencer on this kit's page")
                    }
                    .frame(height: 20)
                    HStack(spacing: 6) {
                        VStack(spacing: 3) {
                            ForEach(0..<4, id: \.self) { row in
                                HStack(spacing: 3) { ForEach(0..<4, id: \.self) { col in KitCell(kit: kit, sound: (3 - row) * 4 + col) } }
                            }
                        }
                        .spot("inst\(instrument.index).cells")
                        if kit.sound.isEmpty, let volume = instrument.synth.knobs["volume"] { Knob(param: volume, size: 28) }
                        else { PluginLevel(id: instrument.pluginSlot).frame(width: 60) }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            .spot("inst\(instrument.index)")
        }
    }
}

/// One drum of a second kit: a click plays it, its dot switches it off, a right-click changes it.
private struct KitCell: View {
    let kit: KitModel
    let sound: Int
    @Environment(AppModel.self) private var app

    var body: some View {
        let off = kit.off[sound], color = Theme.families[DrumKit.family(sound)]
        let detail = off ? "off" : (!kit.sound.isEmpty ? "kit" : (kit.custom[sound].isEmpty ? DrumKit.variants[kit.variants[sound]] : "your sound"))
        HStack(spacing: 2) {
            Button { kit.selected = sound; kit.machine.hit(sound, velocity: 0.8) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(kit.name(sound)).font(Theme.label(9.5)).foregroundStyle(Theme.text.opacity(off ? 0.4 : 1)).lineLimit(1).minimumScaleFactor(0.6)
                    Text(detail + (!off && kit.level[sound] < 1 ? " · \(Int(kit.level[sound] * 100))%" : "")).font(Theme.label(8)).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(.leading, 5).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).walkable()
            Button { kit.off[sound].toggle(); app.saveSoon() } label: {
                Circle().fill(off ? Color.white.opacity(0.12) : color).frame(width: 8, height: 8)
                    .overlay(Circle().strokeBorder(color.opacity(0.8), lineWidth: 1))
                    .frame(width: 17).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain).walkable()
            .accessibilityLabel(DrumKit.names[sound] + (off ? " off" : " on"))
            .help(off ? "Switch \(DrumKit.names[sound]) back on" : "Switch \(DrumKit.names[sound]) off: it stays in the pattern but makes no sound")
        }
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color.opacity(off ? 0.05 : 0.16)))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(color.opacity(kit.selected == sound ? 1 : 0.4), lineWidth: 1).allowsHitTesting(false))
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            kit.load(url, on: sound)
            return true
        }
        .contextMenu { KitSoundMenu(kit: kit, sound: sound) }
    }
}

/// What a drum of a second kit can be given: its character, its level, its switch.
struct KitSoundMenu: View {
    let kit: KitModel
    let sound: Int
    @Environment(AppModel.self) private var app

    var body: some View {
        Button(kit.off[sound] ? "Switch on" : "Switch off") { kit.off[sound].toggle(); app.saveSoon() }
        Divider()
        if kit.custom[sound].isEmpty {
            Text(DrumKit.names[sound] + ": character")
            ForEach(DrumKit.variants.indices, id: \.self) { v in
                Button((kit.variants[sound] == v ? "✓ " : "   ") + DrumKit.variants[v]) { kit.setVariant(sound, v) }
            }
        } else {
            Button("Remove my own sound and go back to the built-in one") { kit.resetSound(sound) }
        }
        Divider()
        Menu("Level") {
            ForEach(PadsModel.levels, id: \.self) { level in
                Button((kit.level[sound] == level ? "✓ " : "   ") + "\(Int(level * 100))%") { kit.level[sound] = level; app.saveSoon() }
            }
        }
    }
}

/// The kit it sounds with: a ready-made one, one of the performer's, or a sampled one in a plug-in.
private struct KitMenu: View {
    let kit: KitModel
    @Environment(AppModel.self) private var app

    var body: some View {
        let now = kit.kitName
        Menu {
            if !app.pads.myKits.isEmpty {
                Text("Your kits")
                ForEach(app.pads.myKits, id: \.name) { kept in Button((kept.name == now ? "✓ " : "   ") + kept.name) { kit.use(kept) } }
                Divider()
            }
            ForEach(DrumKit.kits.indices, id: \.self) { i in
                Button((DrumKit.kits[i].name == now ? "✓ " : "   ") + DrumKit.kits[i].name + "  —  " + DrumKit.kits[i].hint) { kit.setKit(i) }
            }
            if !app.pads.realKits.isEmpty {
                Divider()
                Text("Real kits: sampled drums in a plug-in")
                ForEach(app.pads.realKits, id: \.self) { name in Button((kit.sound == name ? "✓ " : "   ") + name) { kit.useReal(name) } }
            }
        } label: { MenuChip(text: "KIT: " + now.uppercased()) }
            .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().spot("inst\(kit.index).kit")
            .help("The sounds of this drum machine. The other drums keep theirs.")
    }
}

/// Ready grooves for a second kit, written on its own track.
struct KitGrooveMenu: View {
    let kit: KitModel
    var small = false
    @Environment(AppModel.self) private var app

    var body: some View {
        Menu {
            ForEach(PadsModel.library.indices, id: \.self) { f in
                Menu(PadsModel.library[f].folder) {
                    ForEach(PadsModel.library[f].grooves.indices, id: \.self) { i in Button(PadsModel.library[f].grooves[i].name) { kit.applyGroove(folder: f, i) } }
                }
            }
            if !app.pads.myFolders.isEmpty {
                Divider()
                ForEach(app.pads.myFolders, id: \.self) { folder in
                    Menu(folder + "  (yours)") { ForEach(app.pads.grooves(in: folder), id: \.name) { g in Button(g.name) { kit.applyMyGroove(g) } } }
                }
            }
            Divider()
            Button("Clear this kit's pattern") { kit.clear() }
            Button("Undo (⌘Z)") { app.seq.undo() }.disabled(!app.seq.canUndo)
        } label: {
            if small { MenuChip(text: "GROOVE") } else {
                Text("GROOVE ▾").font(Theme.label(10)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, 5).frame(maxWidth: .infinity, maxHeight: .infinity).background(KeyFace()).contentShape(Rectangle())
            }
        }
        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden)
        .help("Write a ready groove on this kit's own track, over what its pattern holds. The other drums keep their beat. Undo brings back what was there.")
    }
}
