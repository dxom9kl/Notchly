import Foundation
import CoreGraphics

@main
enum FilmTimelineTests {
    static func near(_ x:Double,_ y:Double) { precondition(abs(x-y)<0.0001,"\(x) and \(y)") }
    static func main() throws {
        var clock = FilmClock()
        precondition(clock.sample(99) == nil)
        clock.begin(100);clock.begin(101)
        near(clock.sample(103)!,3)
        clock.pause(104);clock.pause(105)
        precondition(clock.sample(105) == nil)
        near(clock.elapsed(109),4)
        clock.resume(110)
        precondition(clock.sample(109.999) == nil)
        near(clock.sample(111.5)!,5.5)
        clock.pause(112);clock.resume(113)
        near(clock.elapsed(120),13)

        var edit = FilmEdit(20)
        edit.start = 2;edit.end = 17
        var cut = FilmBlock(.cut,at:4,duration:20);cut.end = 6
        var cut2 = FilmBlock(.cut,at:5,duration:20);cut2.end = 7
        var speed = FilmBlock(.rate,at:5,duration:20);speed.end = 12;speed.value = 2
        var slow = FilmBlock(.rate,at:11,duration:20);slow.end = 14;slow.value = 0.5
        var pause = FilmBlock(.hold,at:10,duration:20);pause.value = 1.25
        let removedPause = FilmBlock(.hold,at:4,duration:20)
        edit.blocks = [speed,cut,cut2,slow,pause,removedPause]
        precondition(edit.valid(20))
        let timeline = FilmTimeline(edit)
        near(timeline.duration,2+2+6+3+1.25)
        near(timeline.source(-4),2);near(timeline.source(0.5),2.5)
        near(timeline.source(2),7);near(timeline.source(3),9)
        near(timeline.source(3.75),10);near(timeline.source(4.75),10)
        near(timeline.target(4.5),2);near(timeline.target(10),3.5);near(timeline.target(10,beforeHold:false),4.75)
        near(timeline.source(100),17)
        var prior = -1.0
        for i in 0...5000 {
            let t = timeline.duration*Double(i)/5000.0
            let mapped = timeline.source(t)
            precondition(mapped >= prior)
            if timeline.piece(t)?.hold == false { near(timeline.target(mapped,beforeHold:false),t) }
            prior = mapped
        }
        let shifted = timeline.intervals(4.5,10.5)
        precondition(shifted.count == 1)
        near(shifted[0].lowerBound,2);near(shifted[0].upperBound,5)
        var history = FilmHistory(edit,duration:20)
        var proposed = edit
        proposed.start = 2.5;precondition(history.put(proposed,group:"trim"))
        proposed.start = 3;precondition(history.put(proposed,group:"trim"))
        history.endGesture();history.undo()
        precondition(history.value == edit && history.canRedo && !history.canUndo)
        history.redo();precondition(history.value == proposed)
        proposed.end = 3.5;precondition(history.put(proposed))
        proposed.end = 2;precondition(!history.put(proposed))
        var empty = edit;empty.start = 4;empty.end = 7
        precondition(!history.put(empty))
        var signals = FilmSignals()
        for i in 0..<180 {
            let x = Double(i)/180
            signals.point(.init(t:Double(i)/15,position:.init(x:x,y:0.2),pressed:[46,52,143].contains(i)))
        }
        precondition(signals.valid)
        precondition(signals.click(3.25)?.pressed == true && signals.click(8) == nil)
        precondition(signals.pointer(3,smooth:0)!.position.x > signals.pointer(3,smooth:1)!.position.x)
        edit.crop = .init(x:0.1,y:0.15,width:0.8,height:0.75)
        edit.zooms(for:signals,amount:2.4,curve:.smooth)
        precondition(edit.blocks.filter(\.automatic).count == 2)
        edit.zooms(for:signals,amount:9,curve:.dynamic)
        precondition(edit.blocks.filter(\.automatic).count == 2)
        let priorZoom = edit
        edit.zooms(for:signals,amount:9,curve:.dynamic)
        precondition(edit == priorZoom)
        var hand = FilmBlock(.zoom,at:8,duration:20)
        hand.end = 11
        var custom = edit
        custom.blocks.append(hand)
        custom.zooms(for:FilmSignals(),amount:2,curve:.smooth)
        precondition(!custom.blocks.contains(where:\.automatic) && custom.blocks.last == hand)
        let before = custom
        var hidden = FilmSignals()
        for (t,point) in [(2.1,CGPoint(x:0.01,y:0.1)),(5.5,CGPoint(x:0.2,y:0.2)),(9.0,CGPoint(x:0.42,y:0.32))] {
            hidden.point(.init(t:t,position:point,pressed:true))
            hidden.point(.init(t:t+0.12,position:point,pressed:false))
        }
        custom.zooms(for:hidden,amount:2.5,curve:.gentle)
        precondition(custom == before)
        custom.zooms(for:signals,amount:2,curve:.smooth)
        precondition(custom.blocks.filter(\.automatic).count == 1 && custom.blocks.contains(hand))
        for i in 0...1000 {
            let rect = edit.viewport(at:Double(i)/50,signals:signals)
            precondition(edit.crop.insetBy(dx:-0.0001,dy:-0.0001).contains(rect))
        }
        var z = FilmExport()
        let dimensions = CGSize(width:2001,height:1145)
        for side in FilmExport.sides+[0] {
            z.longSide = side
            let size = z.output(dimensions,edit)
            precondition(Int(size.width)%2 == 0 && Int(size.height)%2 == 0)
            precondition(size.width <= dimensions.width && (side == 0 || size.width <= CGFloat(side)))
        }
        let srt = "1\n00:00:04,500 --> 00:00:10,500\nВперёд\nLine 2\n\n2\n00:00:05,000 --> 00:00:06,000\ncut\n"
        let captions = FilmCaptions.read(srt,duration:20)
        precondition(captions.count == 2)
        edit.blocks += captions
        precondition(FilmCaptions.srt(edit) == "1\n00:00:02,000 --> 00:00:05,000\nВперёд\nLine 2\n")
        let span = "1\n00:00:00,000 --> 00:00:20,010\nStart to end"
        var captionsOnly = edit
        captionsOnly.blocks.removeAll { $0.effect == .caption }
        precondition(FilmCaptions.srt(captionsOnly).isEmpty)
        captionsOnly.blocks += FilmCaptions.read(span,duration:20)
        let final = FilmCaptions.read(FilmCaptions.srt(captionsOnly),duration:200)
        precondition(final.count == 1 && final[0].start == 0)
        near(final[0].end,timeline.duration)
        let decoded = try JSONDecoder().decode(FilmEdit.self,from:JSONEncoder().encode(edit))
        precondition(decoded == edit && decoded.valid(20))
        print("FilmTimelineTests passed: synchronized pauses, stale frames, overlapping cuts/rates, freeze anchors, 5001 seek positions, undo, cursor and SRT")
    }
}
