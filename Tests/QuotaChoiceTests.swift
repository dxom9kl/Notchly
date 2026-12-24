import Foundation

@main
struct QuotaChoiceTests {
    static func main() {
        let now = Date()
        typealias W = AgentUsage.Window
        let short = W(minutes:300,share:0.17,resets:now+200)
        let week = W(minutes:10080,share:0.49,resets:now+250)
        let month = W(minutes:44640,share:1.03,resets:now+199)
        let day = W(minutes:1440,share:0.71,resets:now+100)
        let usage:[Agent:AgentUsage] = [.claude:.init(windows:[week,day,day],seen:now),
            .codex:.init(windows:[short,month],seen:now),
            .deepseek:.init(money:.init(left:0.01,currency:"USD"),seen:now)]
        func pick(_ values:[String:String],many:Bool = false,at:Date? = nil,hide:Set<String> = []) -> QuotaChoice {
            QuotaChoice(options:values,usage:usage,now:at ?? now,hidden:hide,multi:many)
        }
        precondition(pick([:]).windows == [month] && pick([:]).agent == .codex)
        precondition(pick([:],hide:["codex"]).agent == .claude)
        precondition(pick(["agent":"codex","quota":"300"]).windows.first?.remaining(at:now) == 0.83)
        precondition(pick(["agent":"claude","quota":"300"]).windows.isEmpty)
        precondition(pick(["agent":"kimi"]).windows.isEmpty)
        precondition(pick(["quota":"43200"]).windows == [month])
        precondition(pick(["agent":"deepseek"]).balance?.left == 0.01)
        precondition(pick(["agent":"deepseek"],hide:["deepseek"]).balance == nil)
        precondition(pick(["agent":"claude"],many:true).windows == [day,week])
        precondition(pick(["agent":"codex","order":"reset"],many:true).windows == [month,short])
        precondition(pick(["agent":"codex","order":"duration"],many:true).windows == [short,month])
        precondition(pick([:],at:now+201).windows == [week])
        precondition(month.remaining(at:now) == 0 && month.remaining(at:now+201) == 1)
        let unknown = QuotaChoice(options:[:],usage:[:],now:now,multi:false,claudeFirst:true)
        precondition(unknown.agent == .claude && unknown.windows.isEmpty && unknown.balance == nil)
        print("PASS — auto and pinned providers, duration, remaining, reset, credit, overage and missing plan")
    }
}
