import Foundation
import CoreGraphics

/// Map a source clock to a single playback clock for preview, audio,
/// subtitles and export. All segment ends are exclusive except the last one.
struct FilmTimeline:Equatable {
    struct Piece:Equatable {
        var start:Double
        var end:Double
        var output:Double
        var duration:Double
        var finish:Double { output+duration }
        var hold:Bool { start == end }
        var rate:Double { (end-start)/duration }
    }
    let start:Double
    let end:Double
    let pieces:[Piece]
    let duration:Double

    init(_ edit:FilmEdit) {
        struct Delta {
            var cuts = 0
            var add = [Int]()
            var remove = [Int]()
            var pause = 0.0
        }
        start = edit.start;end = edit.end
        var changes = [Double:Delta]()
        changes[start] = Delta();changes[end] = Delta()
        for (i,block) in edit.blocks.enumerated() where block.effect.changesTime {
            let a = max(block.start,start),b = min(block.end,end)
            guard a < b,block.valid(max(end,block.end)) else { continue }
            switch block.effect {
            case .cut:
                changes[a,default:.init()].cuts += 1
                changes[b,default:.init()].cuts -= 1
            case .rate:
                changes[a,default:.init()].add.append(i)
                changes[b,default:.init()].remove.append(i)
            case .hold:
                if block.start >= start { changes[a,default:.init()].pause += block.value }
            default:break
            }
        }
        var tracks = [Piece](),speed = IndexSet(),cuts = 0,output = 0.0
        let times = changes.keys.sorted()
        for (lo,hi) in zip(times,times.dropFirst()) {
            guard let delta = changes[lo] else { continue }
            cuts += delta.cuts
            for i in delta.remove { speed.remove(i) }
            for i in delta.add { speed.insert(i) }
            if cuts > 0 { continue }
            if delta.pause > 0 {
                tracks.append(.init(start:lo,end:lo,output:output,duration:delta.pause))
                output += delta.pause
            }
            let rate = speed.last.map { edit.blocks[$0].value } ?? 1
            let length = (hi-lo)/rate
            guard length >= 0.0001 else { continue }
            if let item = tracks.last,item.end == lo,abs(item.rate-rate) < 0.00001 {
                tracks[tracks.count-1].end = hi
                tracks[tracks.count-1].duration += length
            } else {
                tracks.append(.init(start:lo,end:hi,output:output,duration:length))
            }
            output += length
        }
        duration = output;pieces = tracks
    }
    func piece(_ t:Double) -> Piece? {
        if let i = pieces.filmLast(t,by:\.output) { return pieces[i] }
        return pieces.first
    }
    func source(_ t:Double) -> Double {
        guard let part = piece(t) else { return start }
        return min(part.end,part.start+max(0,t-part.output)*part.rate)
    }
    func target(_ seconds:Double,beforeHold:Bool = true) -> Double {
        guard var i = pieces.filmLast(seconds,by:\.start) else { return 0 }
        if beforeHold,i > 0,pieces[i-1].hold,abs(pieces[i-1].start-seconds) < 0.000001 { i -= 1 }
        let item = pieces[i]
        if item.hold { return item.output }
        return min(item.finish,item.output+max(0,seconds-item.start)/item.rate)
    }

    func intervals(_ from:Double,_ to:Double) -> [ClosedRange<Double>] {
        var result = [ClosedRange<Double>]()
        for item in pieces {
            let a:Double,b:Double
            if item.hold {
                guard item.start >= from,item.start < to else { continue }
                a = item.output;b = item.finish
            } else {
                let src = max(item.start,from),dst = min(item.end,to)
                guard src < dst else { continue }
                a = item.output+(src-item.start)/item.rate
                b = item.output+(dst-item.start)/item.rate
            }
            if let last = result.last,abs(last.upperBound-a) <= 0.0001 {
                result[result.count-1] = last.lowerBound...b
            } else { result.append(a...b) }
        }
        return result
    }
    var usable:Bool { duration > 0 && duration.isFinite && duration <= 172800 }
}

struct FilmHistory {
    private(set) var value:FilmEdit
    private var back = [FilmEdit]()
    private var next = [FilmEdit]()
    private var gesture:String?
    let duration:Double
    init(_ edit:FilmEdit,duration:Double) { value = edit;self.duration = duration }
    var canUndo:Bool { !back.isEmpty }
    var canRedo:Bool { !next.isEmpty }
    @discardableResult mutating func put(_ edit:FilmEdit,group:String? = nil) -> Bool {
        guard value != edit,edit.valid(duration),FilmTimeline(edit).usable else { return false }
        if group == nil || gesture != group {
            back.append(value)
            if back.count > 72 { back.removeFirst() }
        }
        next.removeAll();value = edit;gesture = group;return true
    }
    mutating func endGesture() { gesture = nil }
    mutating func undo() {
        guard let last = back.popLast() else { return }
        next.append(value);value = last;endGesture()
    }
    mutating func redo() {
        guard let target = next.popLast() else { return }
        back.append(value);value = target;endGesture()
    }
}

struct FilmExport:Equatable,Codable {
    var format = FilmContainer.mp4
    var quality = FilmQuality.high
    var longSide = 0
    var gifFPS = 15
    var fps = 30
    static let sides = [3840,2560,1920,1280,960,640]
    var valid:Bool {
        (longSide == 0 || Self.sides.contains(longSide)) && (5...30).contains(gifFPS) && (1...120).contains(fps)
    }
    var cadence:Int { format == .gif ? gifFPS:fps }
    func unscaled(_ source:CGSize,_ edit:FilmEdit) -> CGSize {
        edit.style.frame.layout(edit.crop.using(source).size).size
    }
    func output(_ source:CGSize,_ edit:FilmEdit,preview:Int = 0) -> CGSize {
        let body = unscaled(source,edit)
        let longest = max(body.width,body.height)
        let limit = preview > 0 ? preview:longSide
        let scale = limit > 0 ? min(1,CGFloat(limit)/max(1,longest)):1
        func even(_ n:CGFloat) -> CGFloat { max(2,(n*scale/2).rounded(.down)*2) }
        return .init(width:even(body.width),height:even(body.height))
    }
    func bitRate(_ size:CGSize) -> Int {
        let level:Double = quality == .high ? 0.165:quality == .balanced ? 0.092:0.052
        let raw = size.width*size.height*Double(fps)*level
        return Int(min(135_000_000,max(420_000,raw)))
    }
    func canCopy(source:URL,size:CGSize,edit:FilmEdit,duration:Double,rate:Double,signals:FilmSignals,camera:Bool) -> Bool {
        source.pathExtension.lowercased() == "mp4" && format == .mp4 && quality == .high &&
        output(size,edit) == size && abs(rate-Double(fps)) < 0.1 && edit == FilmEdit(duration) &&
        signals == FilmSignals() && !camera
    }
}

enum FilmCaptions {
    static func stamp(_ seconds:Double) -> String {
        let ms = Int((max(0,seconds)*1000).rounded())
        return String(format:"%02d:%02d:%02d,%03d",ms/3600000,ms/60000%60,ms/1000%60,ms%1000)
    }
    static func parseTime(_ value:String) -> Double? {
        let parts = value.trimmingCharacters(in:.whitespaces).replacingOccurrences(of:",",with:".").split(separator:":")
        guard parts.count == 3,let h = Double(parts[0]),let m = Double(parts[1]),let s = Double(parts[2]),
              h >= 0,h < 1000,m >= 0,m < 60,s >= 0,s < 60 else { return nil }
        return h*3600+m*60+s
    }
    static func read(_ text:String,duration:Double) -> [FilmBlock] {
        guard text.utf8.count <= 5_000_000 else { return [] }
        let normalized = text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
        return normalized.components(separatedBy:"\n\n").prefix(10000).compactMap { entry in
            let lines = entry.split(separator:"\n").map(String.init)
            guard let index = lines.firstIndex(where:{ $0.contains("-->") }),index+1 < lines.count else { return nil }
            let times = lines[index].components(separatedBy:"-->")
            guard times.count == 2,let from = parseTime(times[0]),let to = parseTime(times[1]),from < to,from < duration else { return nil }
            var caption = FilmBlock(.caption,at:from,duration:duration)
            caption.start = from;caption.end = min(duration,to)
            caption.content = lines[(index+1)...].joined(separator:"\n")
            return caption.valid(duration) ? caption:nil
        }
    }
    static func srt(_ edit:FilmEdit) -> String {
        let timeline = FilmTimeline(edit)
        var result = [String]()
        for caption in edit.blocks.sorted(by:{ $0.start < $1.start }) where caption.effect == .caption {
            let line = caption.content.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            for interval in timeline.intervals(caption.start,caption.end) where interval.upperBound-interval.lowerBound >= 0.001 {
                result.append("\(result.count+1)\n\(stamp(interval.lowerBound)) --> \(stamp(interval.upperBound))\n"+line)
            }
        }
        return result.joined(separator:"\n\n")+(result.isEmpty ? "":"\n")
    }
}
