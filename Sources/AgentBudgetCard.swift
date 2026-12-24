import SwiftUI

/// Per-widget local targets do not change a provider's allowance or spend
/// credits. A payment balance and a token counter never share a progress bar.
struct AgentBudgetCard:View {
    let budget:AgentTotals.Budget
    let month:AgentTotals.Month
    let partial:Bool

    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label(tr("Цей місяць","This month","Этот месяц"),systemImage:"calendar")
                    .font(.system(size:13,weight:.semibold))
                Spacer()
                if partial { Text("≈").font(.headline).foregroundStyle(.secondary) }
            }
            metric(.tokens,label:tr("Токени","Tokens","Токены"),value:month.tokens,tint:Color(dock:0xa89df9))
            metric(.responses,label:tr("Відповіді","Responses","Ответы"),value:month.responses,tint:Color(dock:0x54c9d7))
                .help(tr("Кількість унікальних звітів з токенами.","Counts unique reports containing tokens.","Число уникальных отчётов с токенами."))
            if let credits = budget[.credits] {
                Divider()
                HStack {
                    Text(tr("Кредити скидання · вручну","Reset credits · manual","Кредиты сброса · вручную"))
                    Spacer()
                    Text(credits.formatted()).monospacedDigit()
                }.foregroundStyle(.secondary)
            }
        }
        .font(.system(size:12,weight:.medium))
        .padding(13).background(.primary.opacity(0.065),in:RoundedRectangle(cornerRadius:14))
        .overlay { RoundedRectangle(cornerRadius:14).strokeBorder(.primary.opacity(0.065)) }
    }
    private func metric(_ unit:AgentTotals.Budget.Unit,label:String,value:Int,tint:Color) -> some View {
        let goal = budget.status(unit,month:month)
        return VStack(alignment:.leading,spacing:4) {
            HStack(spacing:6) {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                if let goal {
                    let count = (goal.excess > 0 ? goal.excess:goal.left).formatted()
                    let excess = tr("Понад ціль на \(count)","\(count) over","Сверх цели на \(count)")
                    let left = tr("Лишилося \(count)","\(count) left","Осталось \(count)")
                    Text(goal.excess > 0 ? excess:left)
                        .foregroundStyle(goal.excess > 0 ? Color.orange:Color.primary)
                        .lineLimit(1).minimumScaleFactor(0.82)
                } else { Text(month.reported ? value.formatted():"—") }
            }.monospacedDigit()
            if let goal {
                let left = 1-goal.fraction
                let fill = left < 0.15 ? Color.orange:tint
                GeometryReader { geo in
                    Capsule().fill(.primary.opacity(0.12))
                        .overlay(alignment:.leading) {
                            Capsule().fill(LinearGradient(colors:[fill.opacity(0.65),fill],startPoint:.leading,endPoint:.trailing))
                                .frame(width:max(0,geo.size.width*left))
                        }
                }.frame(height:5).accessibilityHidden(true)
                HStack {
                    Text("\(goal.used.formatted()) / \(goal.limit.formatted())")
                    Spacer()
                    Text(left,format:.percent.precision(.fractionLength(0))).foregroundStyle(fill)
                        .accessibilityLabel(tr("Залишок","Remaining","Остаток"))
                }.font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }
        }.accessibilityElement(children:.combine)
    }
}
