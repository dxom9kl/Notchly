import SwiftUI
import Speech

extension FilmInspector {
    @ViewBuilder var subtitles:some View {
        let entries = doc.edit.blocks.filter { $0.effect == .caption }.sorted { $0.start < $1.start }
        if doc.source.sounds>0 {
            head(tr("Розпізнавання на Mac","On-device recognition","Распознавание на Mac"))
            Picker("",selection:$doc.speechLanguage) {
                ForEach(FilmLanguages.codes,id:\.self) { id in
                    Text(Locale.current.localizedString(forIdentifier:id) ?? id).tag(id)
                }
            }.labelsHidden()
            Button { doc.transcribe() } label:{
                Text(entries.isEmpty ? tr("Створити субтитри","Generate captions","Создать субтитры"):
                     tr("Створити заново","Regenerate","Сгенерировать заново")).frame(maxWidth:.infinity)
            }
            hint(tr("Тільки на пристрої. Для окремих мов можуть знадобитися моделі Apple.",
                    "Works on this Mac. Some languages need Apple speech models.",
                    "Обработка на этом Mac. Для некоторых языков нужны модели Apple."))
            Divider()
        }
        toggle(tr("Показувати субтитри","Show captions","Показывать субтитры"),\.subtitles)
        HStack(spacing:7) {
            Button { doc.add(.caption) } label:{ Image(systemName:"plus") }.help(tr("Додати","Add"))
            Button(tr("Імпорт SRT","Import SRT","Импорт SRT")) { doc.importCaptions() }
            Button(tr("Експорт SRT","Export SRT","Экспорт SRT")) { doc.captionsFile() }.disabled(entries.isEmpty)
        }
        Divider()
        if !entries.isEmpty {
            HStack {
                head(tr("Субтитри","Captions","Субтитры")+" · \(entries.count)")
                Spacer()
                Button(tr("Очистити","Clear","Очистить")) { doc.alter { $0.blocks.removeAll { $0.effect == .caption } } }
            }
            LazyVStack(alignment:.leading,spacing:7) {
                ForEach(entries) { entry in
                    Button { doc.select(entry) } label:{
                        HStack(alignment:.top,spacing:8) {
                            Text(FilmSession.clock(entry.start,precise:true)).monospacedDigit().foregroundStyle(.secondary)
                            Text(entry.content).lineLimit(3).multilineTextAlignment(.leading)
                            Spacer()
                        }.padding(8).frame(maxWidth:.infinity)
                            .background(.white.opacity(0.075),in:RoundedRectangle(cornerRadius:7))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

private enum FilmLanguages {
    static let codes = Array(Set(SFSpeechRecognizer.supportedLocales().map(\.identifier)+[Locale.current.identifier])).sorted {
        (Locale.current.localizedString(forIdentifier:$0) ?? $0) < (Locale.current.localizedString(forIdentifier:$1) ?? $1)
    }
}
