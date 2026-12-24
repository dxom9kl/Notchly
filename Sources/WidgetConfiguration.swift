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
    var body:some View {
        switch widget {
        case .world,.time,.dial,.watch,.seconds,.dayTime,.dateLine,.flip,.dayRing,.bigTime,.dayNumber,.monthDots,.yearDots,.stacked,.week:
            divider
            row(tr("Часовий пояс","Time zone"),tr("Шукай місто за англійською назвою.","Search city names in English.")) {
                TextField(tr("Місто","City"),text:$zoneQuery).textFieldStyle(.roundedBorder).frame(width:115)
                Picker("",selection:option("zone")) {
                    Text(tr("Системний","Local")).tag("")
                    ForEach(TimeZone.knownTimeZoneIdentifiers.filter {
                        zoneQuery.isEmpty || $0 == entry.options["zone"] ||
                        $0.replacingOccurrences(of:"_",with:" ").localizedCaseInsensitiveContains(zoneQuery)
                    },id:\.self) { id in Text(id.replacingOccurrences(of:"_",with:" ")).tag(id) }
                }.labelsHidden().frame(width:165)
            }
        case .limit,.limits:
            divider; row(tr("Агент","Agent")) {
                Picker("",selection:option("agent","codex")) {
                    ForEach(Agent.allCases,id:\.self) { agent in Text(agent.name).tag(agent.rawValue) }
                }.labelsHidden().fixedSize()
            }
        case .terminal: DockTerminalOptions(store:store)
        case .windows: divider; route(.windows)
        case .track,.art,.player,.miniPlayer,.titleOnly: divider; route(.media)
        case .agents,.sessions,.usage: divider;route(.agents)
        case .voice,.picker,.history,.capture: divider;route(.shots)
        default: EmptyView()
        }
    }
    private func route(_ page:SettingsPage)->some View {
        Button { store.displaySettings(page) } label:{ Label(page.title,systemImage:"arrow.up.right.square") }.padding(.vertical,9)
    }
}
