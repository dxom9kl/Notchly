import SwiftUI

/// The lyrics of the song that plays. They are looked up only while they are on the screen and never saved.
@MainActor
final class SongWords: ObservableObject {
    enum State: Equatable { case silent, loading, words(Lyrics), instrumental, missing, offline }
    @Published private(set) var state = State.silent
    private(set) var song: Song?
    private let library: LyricsLibrary
    private var known: [Song: State] = [:]
    private var search: Task<Void, Never>?

    init(library: LyricsLibrary = LyricsLibrary()) { self.library = library }

    func follow(_ next: Song?) {
        guard next != song else { return }
        song = next
        look()
    }

    func retry() { look() }

    private func look() {
        search?.cancel()
        guard let song else { return state = .silent }
        if let found = known[song] { return state = found }
        state = .loading
        search = Task { [library] in
            // Players send the details of a new song in pieces.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let result: State
            do {
                result = switch try await library.find(song) {
                case .words(let lyrics): .words(lyrics)
                case .instrumental: .instrumental
                case .missing: .missing
                }
            } catch { result = .offline }
            guard !Task.isCancelled, self.song == song else { return }
            if result != .offline {
                if known.count > 30 { known = [:] }
                known[song] = result
            }
            state = result
        }
    }
}

/// The words beside the player. Timed ones follow the song, and a click on a line goes there.
struct LyricsColumn: View {
    @ObservedObject var words: SongWords
    let player: Player
    let still: Bool
    var large = false

    var body: some View {
        Group {
            switch words.state {
            case .words(let lyrics): LyricsList(lyrics: lyrics, player: player, still: still, large: large).id(words.song)
            case .loading: ProgressView().controlSize(.small)
            case .silent: note("music.note", tr("Увімкни пісню, і тут з’явиться її текст", "Play a song to see its lyrics"))
            case .instrumental: note("pianokeys", tr("Тут співає лише музика", "Only the music sings here"))
            case .missing: note("text.magnifyingglass", tr("Тексту цієї пісні не знайшлось", "No lyrics found for this song"))
            case .offline:
                VStack(spacing: 9) {
                    note("wifi.exclamationmark", tr("Не вдалося завантажити текст", "The lyrics couldn’t be loaded"))
                    Button(action: words.retry) {
                        Text(tr("Спробувати ще раз", "Try Again")).font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 12).frame(height: 25).tile(in: Capsule())
                    }.buttonStyle(SoftAction())
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(still ? nil : .easeOut(duration: 0.2), value: words.state)
    }

    private func note(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(obLilac)
            Text(text).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
        }.padding(.horizontal, 14)
    }
}

private struct LyricsList: View {
    let lyrics: Lyrics
    let player: Player
    let still: Bool
    let large: Bool
    @State private var current: Int?
    /// While somebody scrolls, the list stays where they put it.
    @State private var restUntil = Date.distantPast

    /// A line lights up a little early, because the eye needs a moment.
    private static let lead = 0.18

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.vertical, showsIndicators: false) {
                // Only the lines on the screen take part in the movement.
                LazyVStack(spacing: large ? 12 : 10) {
                    ForEach(lyrics.lines) { line in row(line) }
                }
                .padding(.vertical, lyrics.isTimed ? 74 : 20).frame(maxWidth: .infinity)
            }
            .modifier(ScrollRest(until: $restUntil))
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2),
                                         .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .task {
                guard lyrics.isTimed else { return }
                current = lyrics.index(at: player.position + Self.lead)
                reader.scrollTo(current ?? 0, anchor: .center)
                while !Task.isCancelled {
                    // A pause, a jump and another speed are noticed within this time.
                    try? await Task.sleep(for: .milliseconds(120))
                    let line = lyrics.index(at: player.position + Self.lead)
                    guard line != current else { continue }
                    // One movement with an end. The long tail of a spring would keep the processor busy for nothing.
                    withAnimation(still ? nil : .timingCurve(0.3, 0, 0.15, 1, duration: 0.42)) {
                        current = line
                        if let line, Date() > restUntil { reader.scrollTo(line, anchor: .center) }
                    }
                }
            }
        }
    }

    private func row(_ line: Lyrics.Line) -> some View {
        let away = lyrics.isTimed ? abs(line.id - (current ?? -1)) : 1
        return Text(line.text.isEmpty ? "♪" : line.text)
            .font(.system(size: large ? 21 : 16, weight: .semibold)).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, large ? 30 : 0).frame(maxWidth: .infinity)
            .scaleEffect(away == 0 ? 1 : 0.93)
            .opacity(!lyrics.isTimed ? 0.88 : away == 0 ? 1 : away == 1 ? 0.5 : 0.34)
            .contentShape(Rectangle())
            .onTapGesture {
                guard let time = line.time else { return }
                restUntil = .distantPast
                player.jump(to: time)
            }
            .id(line.id)
            .accessibilityAddTraits(line.time == nil ? [] : .isButton)
    }
}

private struct ScrollRest: ViewModifier {
    @Binding var until: Date

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .decelerating { until = Date(timeIntervalSinceNow: 3) }
            }
        } else { content }
    }
}
