import SwiftUI

struct DockWidgetConfiguration: SettingsPart {
    let store:DockStore
    let entry:DockEntry
    let profile:UUID
    let widget:DockWidget
    @State private var zoneQuery = ""
    private func option(_ key:String,_ fallback:String = "") -> Binding<String> {
        Binding(get:{ entry.options[key] ?? fallback },set:{ value in
            store.edit(entry.id,profile:profile) { $0.options[key] = value.isEmpty ? nil:value }
        })
    }
    private func budget(_ unit:AgentTotals.Budget.Unit,_ label:String,_ info:String) -> some View {
        let value = option(unit.key)
        return row(label,info) {
            TextField("—",text:Binding(get:{ value.wrappedValue },set:{ value.wrappedValue = AgentTotals.Budget.digits($0) }))
                .textFieldStyle(.roundedBorder).frame(width:142).multilineTextAlignment(.trailing)
                .monospacedDigit().accessibilityLabel(label)
        }
    }
    var body:some View {
        switch widget {
        case .world,.time,.dial,.watch,.seconds,.dayTime,.dateLine,.flip,.dayRing,.bigTime,.dayNumber,.monthDots,.yearDots,.stacked,.week:
            divider
            row(tr("Часовий пояс","Time zone"),tr("Шукай місто за англійською назвою.","Search city names in English.")) {
                TextField(tr("Місто","City"),text:$zoneQuery).textFieldStyle(.roundedBorder).frame(width:115)
                Picker("",selection:option("zone",widget == .world ? "America/New_York":"")) {
                    Text(tr("Системний","Local")).tag(widget == .world ? "local":"")
                    ForEach(TimeZone.knownTimeZoneIdentifiers.filter {
                        zoneQuery.isEmpty || $0 == entry.options["zone"] ||
                        $0.replacingOccurrences(of:"_",with:" ").localizedCaseInsensitiveContains(zoneQuery)
                    },id:\.self) { id in Text(id.replacingOccurrences(of:"_",with:" ")).tag(id) }
                }.labelsHidden().frame(width:165)
            }
            if [.time,.dayTime,.world,.seconds,.bigTime].contains(widget) {
                divider
                row(tr("Формат часу","Clock format","Формат времени")) {
                    Picker("",selection:option("clockFormat","24")) {
                        Text("13:45").tag("24")
                        Text("01:45 PM").tag("12")
                    }.labelsHidden().pickerStyle(.segmented).frame(width:170)
                }
            }
        case .limit,.limits:
            divider; row(tr("Агент","Agent","Агент")) {
                Picker("",selection:option("agent")) {
                    Text(tr("Автоматично","Automatic","Автоматически")).tag("")
                    ForEach(Agent.allCases,id:\.self) { agent in Text(agent.name).tag(agent.rawValue) }
                }.labelsHidden().fixedSize()
            }
            if widget == .limit {
                divider
                row(tr("Період","Period","Период")) {
                    Picker("",selection:option("quota")) {
                        Text(tr("Найменший залишок","Least remaining","Меньше всего осталось")).tag("")
                        ForEach([300,1440,10080,43200],id:\.self) { minutes in
                            Text(AgentUsage.Window(minutes:minutes,share:0,resets:nil).title).tag(String(minutes))
                        }
                    }.labelsHidden().fixedSize()
                }
            } else {
                divider
                row(tr("Порядок","Order","Порядок")) {
                    Picker("",selection:option("order","remaining")) {
                        Text(tr("За залишком","By remaining quota","По остатку")).tag("remaining")
                        Text(tr("За періодом","By period","По периоду")).tag("duration")
                        Text(tr("За часом оновлення","By reset","По времени сброса")).tag("reset")
                    }.labelsHidden().fixedSize()
                }
            }
            divider
            route(.agents)
        case .terminal: DockTerminalOptions(store:store)
        case .windows: divider; route(.windows)
        case .track,.art,.player,.miniPlayer,.titleOnly: divider; route(.media)
        case .usage:
            divider
            row(tr("Динаміка за 30 днів","30-day chart","График за 30 дней")) {
                Picker("",selection:option("chart","columns")) {
                    Text(tr("Стовпчики","Bars","Столбцы")).tag("columns")
                    Text(tr("Лінії","Lines","Линии")).tag("line")
                    Text(tr("Область","Area","Область")).tag("area")
                }.pickerStyle(.segmented).labelsHidden().frame(width:244)
            }
            divider
            budget(.tokens,tr("Токени на місяць","Monthly tokens","Токены на месяц"),
                   tr("Локальна ціль. Залиш порожнім, щоб вимкнути.","Local target. Leave blank to turn it off.","Личная цель. Оставь поле пустым, чтобы отключить."))
            divider
            budget(.responses,tr("Відповіді на місяць","Monthly responses","Ответы за месяц"),
                   tr("Тільки унікальні звіти з токенами.","Unique reports with token counts only.","Учитываются только уникальные отчёты с токенами."))
            divider
            budget(.credits,tr("Кредити скидання","Reset credits","Кредиты сброса"),
                   tr("Ручна позначка, без списань.","A manual note. No charges.","Укажи остаток вручную. Списаний не будет."))
            divider
            route(.agents)
        case .agents,.sessions: divider;route(.agents)
        case .voice,.picker,.history,.capture: divider;route(.shots)
        default: EmptyView()
        }
    }
    private func route(_ page:SettingsPage)->some View {
        Button { store.displaySettings(page) } label:{ Label(page.title,systemImage:"arrow.up.right.square") }.padding(.vertical,9)
    }
}
