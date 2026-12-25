import SwiftUI

/// Home in one row. Which parts it has is up to the person, and its width follows them.
struct Overview: View {
    @ObservedObject var hub: Hub

    var body: some View {
        let blocks = hub.homeBlocks, still = !hub.options.behavior.animations
        HStack(spacing: (HomeBlock.gap - 1) / 2) {
            ForEach(blocks, id: \.self) { block in
                if block != blocks.first { HomeLine() }
                Group {
                    switch block {
                    case .music: PlayerCard(player: hub.player) { hub.visit(.music) }
                    case .apps: HomeApps(hub: hub, catalog: hub.apps)
                    case .agents: HomeAgents(agents: hub.agents, still: still) { hub.showActivity() }
                    case .monitor: HomeMonitor(monitor: hub.monitor) { hub.visit(.monitor) }
                    case .files: HomeFiles(shelf: hub.shelf) { hub.visit(.shelf) }
                    case .clipboard: HomeClip(clipboard: hub.clipboard) { hub.visit(.clipboard) }
                    case .hamster: HomeHamster(hub: hub)
                    case .clock:
                        Button { AppCatalog.open("/System/Applications/Calendar.app") } label: { HomeClock(options: hub.options.home, photo: hub.clockPhoto) }
                            .buttonStyle(SoftAction()).help(tr("Відкрити календар", "Open calendar"))
                            .keySpot("home.clock", round: 43) { AppCatalog.open("/System/Applications/Calendar.app") }
                    }
                }.frame(width: block.width(agents: hub.agentCount), height: 100)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// This tile is optional. It observes only changes in playback, never track position.
private struct HomeHamster: View {
    @ObservedObject var hub: Hub
    @State private var playing = false
    @State private var greetings = 0
    @State private var waving = false
    @State private var hovering = false

    var body: some View {
        let mood = HamsterMood.current(hub.activity, playing: playing)
        Button { greetings += 1 } label: {
            if hub.options.compact.liveHamster {
                LiveHamster(side: 82, mood: waving ? .happy : hovering && mood == .idle ? .curious : mood,
                            moves: hub.options.behavior.animations)
            } else { Hamster(side: 82) }
        }
        .buttonStyle(SoftAction())
        .disabled(!hub.options.compact.liveHamster)
        .accessibilityLabel(tr("Привітатися з хом’яком", "Say hello to the hamster"))
        .onHover { hovering = $0 }
        .onReceive(hub.player.$isPlaying.removeDuplicates()) { playing = $0 }
        .task(id: greetings) {
            guard greetings > 0 else { return }
            waving = true
            do { try await Task.sleep(for: .seconds(2.2)) } catch { return }
            waving = false
        }
    }
}

private struct HomeLine: View {
    var body: some View {
        LinearGradient(colors: [.white.opacity(0.03), .white.opacity(0.2), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom).frame(width: 1, height: 100)
    }
}

/// The first limit of one or two agents, or what is left on their account.
private struct HomeAgents: View {
    @ObservedObject var agents: Agents
    let still: Bool
    let open: () -> Void

    var body: some View {
        TimelineView(.everyMinute) { moment in
            Button(action: open) {
                HStack(spacing: 14) { ForEach(agents.shown.prefix(2)) { one($0, moment.date) } }.contentShape(Rectangle())
            }.buttonStyle(SoftAction()).help(tr("Відкрити ліміти ШІ", "Open AI limits")).keySpot("home.agents", round: 12, act: open)
        }
    }

    private func one(_ agent: Agent, _ now: Date) -> some View {
        let usage = agents.usage[agent], window = AgentUsage.limiting(usage?.windows ?? [], at: now)
        return VStack(spacing: 4) {
            Group {
                if let window {
                    LimitRing(remaining: window.remaining(at: now), side: 56, line: 5.5, still: still)
                        .help(window.title + " · " + window.left(at: now))
                } else {
                    Circle().stroke(.white.opacity(0.13), lineWidth: 5.5).padding(2.75)
                        .overlay {
                            Text(verbatim: usage?.money?.text ?? "—").font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 8)
                        }
                }
            }
            .frame(width: 56, height: 56)
            .overlay(alignment: .bottomTrailing) { AgentIcon(agent: agent, side: 20).offset(x: 3, y: 2) }
            VStack(spacing: 1) {
                Text(verbatim: agent.name).font(.system(size: 11, weight: .semibold))
                Text(note(usage, window, now)).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.white.opacity(0.74))
            }.lineLimit(1).minimumScaleFactor(0.8)
        }.frame(width: 64).accessibilityElement(children: .combine)
    }

    private func note(_ usage: AgentUsage?, _ window: AgentUsage.Window?, _ now: Date) -> String {
        if let window { return window.reset(from: now).map { tr("до \($0)", "until \($0)", "до \($0)") } ?? tr("залишок", "left") }
        return usage?.money == nil ? " " : tr("на рахунку", "left")
    }
}

/// The processor and the memory as two narrow cards.
private struct HomeMonitor: View {
    @ObservedObject var monitor: SystemMonitor
    let open: () -> Void

    var body: some View {
        let load = monitor.load
        Button(action: open) {
            HStack(spacing: 8) {
                tower("cpu", load.map { SystemLoad.percent($0.processor) }, (load?.processorLevel ?? .calm).color(obLilac), monitor.history.map(\.processor), tr("Процесор", "Processor"))
                tower("memorychip", load.map { SystemLoad.percent($0.memory) }, (load?.memoryLevel ?? .calm).color(obBlue), monitor.history.map(\.memory), tr("Пам’ять", "Memory"))
            }
        }.buttonStyle(SoftAction()).help(tr("Відкрити монітор", "Open the monitor")).keySpot("home.monitor", round: 14, act: open)
    }

    private func tower(_ symbol: String, _ value: String?, _ tint: Color, _ points: [Double], _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(tint)
            Text(verbatim: value ?? "—").font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .padding(.horizontal, 10).padding(.top, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(alignment: .bottom) { Trend(points: points, tint: tint, level: true).frame(height: 36) }
        .tile().clipShape(.rect(cornerRadius: 14))
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(value ?? "")
    }
}

/// The last files on the shelf, or an invitation to bring some.
private struct HomeFiles: View {
    @ObservedObject var shelf: Shelf
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 8) {
                if shelf.items.isEmpty {
                    Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 27, weight: .medium)).foregroundStyle(obLilac).frame(height: 50)
                    Text(tr("Кинь файл сюди", "Drop a file")).font(.system(size: 11, weight: .semibold))
                } else {
                    ZStack {
                        ForEach(Array(shelf.items.prefix(3).enumerated().reversed()), id: \.element) { place, file in
                            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().interpolation(.high).frame(width: 44, height: 44)
                                .rotationEffect(.degrees([0, -10, 10][place])).offset(x: [0, -15, 15][place], y: place == 0 ? 0 : 1)
                        }
                    }.frame(height: 50)
                    Text(Self.count(shelf.count)).font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(SoftAction()).help(tr("Відкрити файли", "Open files")).keySpot("home.files", round: 12, act: open)
    }

    static func count(_ number: Int) -> String {
        let last = number % 10, tens = number % 100
        let uk = last == 1 && tens != 11 ? "файл" : (2...4).contains(last) && !(12...14).contains(tens) ? "файли" : "файлів"
        return tr("\(number) \(uk)", number == 1 ? "1 file" : "\(number) files")
    }
}

/// The last thing that was copied. A click copies it again.
private struct HomeClip: View {
    @ObservedObject var clipboard: Clipboard
    let open: () -> Void
    @State private var copied = false

    var body: some View {
        let clip = clipboard.latest
        let use = {
            guard let clip else { return open() }
            guard clipboard.copy(clip) else { return open() }
            copied = true
        }
        Button(action: use) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: copied ? "checkmark" : SectionID.clipboard.glyph).foregroundStyle(obLilac)
                    Text(copied ? tr("Скопійовано", "Copied") : tr("Буфер", "Clipboard")).foregroundStyle(.white.opacity(0.78))
                }.font(.system(size: 10.5, weight: .semibold))
                if let clip,clipboard.privatePreview {
                    Label(clip.kind.label,systemImage:clip.kind.glyph).foregroundStyle(.secondary).font(.caption)
                } else if let clip, clip.picture != nil {
                    ClipPicture(clip: clip).clipShape(.rect(cornerRadius: 7))
                } else {
                    Text(clip.map { String($0.text.prefix(160)).trimmingCharacters(in: .whitespacesAndNewlines) }
                         ?? (clipboard.recording ? tr("Тут буде те, що ти скопіюєш.", "What you copy appears here.") : tr("Увімкни історію, щоб бачити скопійоване.", "Turn the history on to see what you copied.")))
                        .font(.system(size: 11, weight: .medium)).multilineTextAlignment(.leading).lineLimit(4)
                }
                Spacer(minLength: 0)
            }
            .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).tile().clipShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(SoftAction()).help(clip == nil ? tr("Відкрити буфер обміну", "Open the clipboard") : tr("Скопіювати ще раз", "Copy it again"))
        .keySpot("home.clip", round: 14, act: use)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.2))
            copied = false
        }
    }
}
