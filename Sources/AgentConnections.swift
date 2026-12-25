import SwiftUI
import AppKit

struct AgentConnections:SettingsPart {
    @ObservedObject var hub:Hub
    @ObservedObject var relay:AgentRelay
    @State private var showing:AgentClient?
    @State private var copied:AgentClient?

    var body:some View {
        heading(tr("Інші клієнти","Other clients","Другие клиенты"))
        group {
            ForEach(AgentClient.allCases) { client in
                if client != AgentClient.allCases.first { divider }
                row(client.name,client.settings) {
                    if relay.rows.contains(where:{ $0.signal.client == client }) {
                        Circle().fill(.mint).frame(width:8,height:8)
                    }
                    Button {
                        copied = nil
                        showing = showing == client ? nil:client
                    } label:{ Image(systemName:showing == client ? "chevron.up":"chevron.down") }
                        .help(tr("Показати конфігурацію","Show configuration","Показать конфигурацию"))
                    Toggle(client.name,isOn:Binding(
                        get:{ hub.options.agents.clients.contains(client.rawValue) },
                        set:{ enabled in
                            if enabled { hub.options.agents.clients.insert(client.rawValue); showing = client }
                            else { hub.options.agents.clients.remove(client.rawValue) }
                        })).labelsHidden().toggleStyle(.switch)
                }
                if showing == client { snippet(client) }
            }
        }
        Text(tr("Встав фрагмент у вказаний файл, зберігши свої правила. Для відключення видали фрагмент. Тільки стан і завершення. Відповідай у самому клієнті.",
                "Merge a snippet into the named file, keeping existing rules. Remove it to disconnect. Activity and completion only. Reply in the source app.",
                "Добавь фрагмент в указанный файл, сохранив свои правила. Для отключения удали фрагмент. Клиент сообщает только о работе и завершении. Ответы остаются в приложении."))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).padding(.horizontal,4)
    }

    @ViewBuilder private func snippet(_ client:AgentClient) -> some View {
        if let path = Bundle.main.executableURL?.path,let config = client.snippet(executable:path) {
            VStack(alignment:.leading,spacing:9) {
                Text(tr("Шлях залежить від поточного розташування Notchly. Після перенесення онови його.",
                        "The path points to this app. Update it after moving Notchly.",
                        "Путь указывает на эту копию Notchly. Если перенесёшь приложение, обнови его."))
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView([.horizontal,.vertical]) {
                    Text(verbatim:config).font(.system(size:11,design:.monospaced))
                        .textSelection(.enabled).padding(11).fixedSize()
                }.frame(height:127).background(.black.opacity(0.14),in:.rect(cornerRadius:10))
                HStack {
                    if let url = URL(string:client.reference) {
                        Link(tr("Інструкція клієнта","Client documentation","Инструкция клиента"),destination:url)
                    }
                    Spacer()
                    Button(copied == client ? tr("Скопійовано","Copied","Скопировано"):tr("Копіювати JSON","Copy JSON","Скопировать JSON")) {
                        let board = NSPasteboard.general
                        board.clearContents()
                        copied = board.setString(config,forType:.string) ? client:nil
                    }
                }
            }.padding(.bottom,14)
        }
    }
}
