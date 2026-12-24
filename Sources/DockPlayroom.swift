import SwiftUI

struct FriendSample:View {
    let kind:DockPet
    let side:CGFloat
    let move:Bool
    var journal = FriendJournal()
    var action:FriendAction?
    var asleep = false
    @Environment(\.accessibilityReduceMotion) private var quiet
    var body:some View {
        if move && !quiet && !asleep {
            TimelineView(.animation(minimumInterval:1/12)) { tick in
                DockFriend(kind:kind,time:tick.date.timeIntervalSinceReferenceDate,side:side,curious:kind != .hamster || action == .pet,step:true,
                           journal:journal,action:action)
            }
        } else {
            DockFriend(kind:kind,time:0,side:side,asleep:asleep,step:false,journal:journal,action:action)
        }
    }
}

struct DockPlayroom: SettingsPart {
    let kind:DockPet
    @ObservedObject var care:DockCare
    let move:Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var resetAll = false
    @State private var confirming = false
    @State private var ball = CGSize.zero
    @State var shopping = false
    @State private var throwTask:Task<Void,Never>?
    private var diary:FriendJournal { care.album.record(kind) }
    private var wearing:FriendItem { diary.equipped(.toy) ?? .ball }
    private var name:String { diary.name.isEmpty ? kind.title:diary.name }
    private var asleep:Bool { diary.sleeping(at:.now) }
    private var play:FriendAction? { care.played == kind ? care.action:nil }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            heading(tr("Разом","Together","Вместе"))
            if care.recovered {
                Label(tr("Збереження пошкоджено. Оригінал відкладено.","Unreadable save. A backup was kept.","Сохранение повреждено. Оригинал сохранён отдельно."),systemImage:"externaldrive.badge.exclamationmark")
                    .foregroundStyle(.orange)
            }
            HStack(spacing:16) {
                playground
                VStack(alignment:.leading,spacing:11) {
                    HStack(spacing:9) {
                        TextField(kind.title,text:Binding(get:{ diary.name },set:{ new in care.change { $0.name(kind,new) } }))
                            .font(.system(size:20,weight:.bold,design:.rounded)).textFieldStyle(.plain)
                            .accessibilityLabel(tr("Ім’я","Name","Имя"))
                        Label("\(care.album.coins)",systemImage:"circle.inset.filled").foregroundStyle(.yellow)
                            .monospacedDigit()
                        Button {
                            care.change { _ = $0.gift(at:.now) }
                        } label: { Image(systemName:"gift.fill") }
                            .help(tr("Щоденний подарунок","Daily gift","Ежедневный подарок"))
                            .disabled(care.album.gifted.map { Calendar.current.isDateInToday($0) } ?? false)
                    }
                    HStack {
                        Text(tr("Рівень ","Level ","Уровень ")+String(diary.level)).fontWeight(.semibold)
                        Spacer()
                        Text(String(format:tr("%d год %02d хв","%d h %02d min","%d ч %02d мин"),diary.minutes/60,diary.minutes%60)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    ProgressView(value:diary.level == 50 ? 50:Double(diary.points%50),total:50).tint(.purple)
                    HStack(spacing:13) {
                        ForEach([FriendAction.treat,.pet,.play,.walk],id:\.self) { need in
                            HStack(spacing:5) {
                                Image(systemName:need.symbol).foregroundStyle(.secondary)
                                ProgressView(value:diary.mood(need,at:.now)).controlSize(.mini).tint(.green)
                            }.help(need.title)
                        }
                    }
                    if asleep {
                        HStack {
                            Image(systemName:"moon.zzz.fill")
                            if let date = diary.asleepUntil { Text(date,style:.timer).monospacedDigit() }
                            Spacer()
                            Button(tr("Розбудити","Wake up","Разбудить")) { care.change { $0.wake(kind) } }
                        }.frame(height:36)
                    } else {
                        HStack(spacing:6) {
                            ForEach(FriendAction.allCases,id:\.self) { action in
                                Button { care.perform(action,for:kind) } label: {
                                    VStack(spacing:4) {
                                        Image(systemName:action.symbol).font(.system(size:16))
                                        Text(action.title).font(.system(size:10)).lineLimit(1).minimumScaleFactor(0.72)
                                    }.frame(maxWidth:.infinity).frame(height:47)
                                        .background(.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
                                }.buttonStyle(DockPressStyle()).disabled(play != nil)
                            }
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.padding(15).background(SettingsPaint.group,in:RoundedRectangle(cornerRadius:15))
            HStack {
                Picker("",selection:$shopping) {
                    Text(tr("Колекція","Collection","Коллекция")).tag(false)
                    Text(tr("Крамниця","Shop","Магазин")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:243)
                Spacer()
                Menu {
                    Button(tr("Спочатку","Start over with ","Начать заново с ")+name) { resetAll = false;confirming = true }
                    Button(tr("Видалити весь прогрес…","Clear all progress…","Сбросить весь прогресс…"),role:.destructive) {
                        resetAll = true;confirming = true
                    }
                } label: { Image(systemName:"ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
            }
            LazyVGrid(columns:[.init(.adaptive(minimum:115,maximum:164),spacing:9)],spacing:10) {
                ForEach(FriendItem.allCases.filter { shopping || care.album.unlocked.contains($0) },id:\.self) { item in
                    product(item)
                }
            }
        }
        .task(id:diary.asleepUntil) {
            guard let end = diary.asleepUntil,asleep else { return }
            do { try await Task.sleep(for:.seconds(min(86400,max(0,end.timeIntervalSinceNow)))) } catch { return }
            if Date() >= end && diary.asleepUntil == end { care.change { $0.wake(kind) } }
        }
        .onDisappear { throwTask?.cancel();throwTask = nil }
        .alert(resetAll ? tr("Очистити весь прогрес?","Reset all pets and purchases?","Сбросить всех питомцев и покупки?"):
                tr("Почати спочатку?","Start over with this pet?","Начать заново с этим питомцем?"),isPresented:$confirming) {
            Button(tr("Скасувати","Cancel","Отмена"),role:.cancel) {}
            Button(tr("Скинути","Reset","Сбросить"),role:.destructive) { care.reset(resetAll ? nil:kind) }
        } message: {
            Text(resetAll ? tr("Зникнуть імена, рівні та колекція.","Names, levels and the whole collection will be removed.","Удалятся имена, уровни и вся коллекция."):
                    tr("Залишаться покупки та інші улюбленці.","Purchases and other pets will be kept.","Покупки и остальные питомцы сохранятся."))
        }
    }

    private var playground:some View {
        ZStack(alignment:.bottom) {
            LinearGradient(colors:[Color(dock:0x3f426e),Color(dock:0x9477a2),Color(dock:0xfcb58e)],startPoint:.topLeading,endPoint:.bottomTrailing)
            Circle().fill(Color(dock:0xffefbd)).frame(width:33,height:33).offset(x:59,y:-109)
            RoundedRectangle(cornerRadius:18).fill(Color(dock:0x4a3852)).frame(height:37).padding(.bottom,-12)
            FriendSample(kind:kind,side:66,move:move && (play != nil || ball != .zero),journal:diary,
                         action:play,asleep:asleep)
                .offset(x:-12+(move && !still ? min(27,max(-27,(64+ball.width)*0.38))*(ball == .zero ? 0:1):0),y:-24)
            if !asleep {
                Image(systemName:wearing.symbol).foregroundStyle(weaColor)
                    .font(.system(size:24,weight:.semibold)).padding(8).contentShape(Circle())
                    .offset(x:64+ball.width,y:-16+ball.height)
                    .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged { value in
                        throwTask?.cancel()
                        throwTask = nil
                        ball = FriendThrow.clamp(value.translation)
                    }.onEnded { value in
                        playBall(velocity:value.predictedEndTranslation)
                    })
                    .accessibilityLabel(FriendAction.play.title)
                    .accessibilityAction { playBall(velocity:CGSize(width:-116,height:-78)) }
            }
        }
        .frame(width:192,height:157)
        .clipShape(RoundedRectangle(cornerRadius:13,style:.continuous))
    }
    private func playBall(velocity:CGSize) {
        throwTask?.cancel()
        care.perform(.play,for:kind)
        guard !still,move else { ball = .zero;return }
        var toss = FriendThrow(start:ball,predicted:velocity)
        throwTask = Task { @MainActor in
            var last = ProcessInfo.processInfo.systemUptime
            while !toss.settled {
                do { try await Task.sleep(for:.milliseconds(32)) } catch { return }
                guard !Task.isCancelled,!asleep else { return }
                let now = ProcessInfo.processInfo.systemUptime
                toss.step(now-last);last = now
                ball = toss.offset
            }
            withAnimation(.spring(response:0.41,dampingFraction:0.64)) { ball = .zero }
            throwTask = nil
        }
    }
    private var weaColor:Color { wearing == .toy || wearing == .comet ? .yellow:wearing == .yarn ? .pink:.mint }
    private func tint(_ item:FriendItem) -> Color {
        switch item.rarity {
        case .common:.mint
        case .rare:Color(dock:0x60b7fd)
        case .epic:Color(dock:0xc894ff)
        case .legendary:.yellow
        }
    }
    private func product(_ item:FriendItem) -> some View {
        let owned = care.album.unlocked.contains(item)
        let selected = diary.wearing(item)
        let limited = !owned && diary.level < item.level
        let price = !owned && care.album.coins < item.cost
        return Button {
            care.change { album in
                if owned || album.buy(kind,item) { album.wear(kind,item) }
            }
        } label: {
            VStack(spacing:7) {
                Image(systemName:item.symbol).font(.system(size:22))
                    .foregroundStyle(tint(item))
                Text(item.rarity.title).font(.system(size:10,weight:.medium)).foregroundStyle(.secondary)
                Text(item.title).font(.system(size:12,weight:.medium)).lineLimit(1).minimumScaleFactor(0.75)
                if limited {
                    Label(tr("Рівень ","Level ","Уровень ")+String(item.level),systemImage:"lock.fill")
                } else if owned {
                    Text(selected ? tr("Використовується","Equipped","Выбрано"):tr("Обрати","Use","Выбрать"))
                } else {
                    Label(String(item.cost),systemImage:"circle.inset.filled").foregroundStyle(.yellow)
                }
            }.font(.caption).frame(maxWidth:.infinity).frame(height:110)
                .background(SettingsPaint.group,in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(selected ? SettingsPaint.accent:SettingsPaint.line,lineWidth:selected ? 2:1))
        }.buttonStyle(DockPressStyle()).disabled(limited || price || asleep)
    }
}
