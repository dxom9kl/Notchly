import Foundation
import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

enum FilmError:LocalizedError {
    case input,empty,format,output,aborted,project,source,stream,lowDisk,timeout,camera,microphone,microphoneLost
    var errorDescription:String? {
        switch self {
        case .input:tr("Відео неможливо відкрити.","Cannot open this movie.","Не удалось открыть видео.")
        case .empty:tr("Не отримано жодного кадру.","No video frames arrived.","Не получено ни одного кадра.")
        case .format:tr("Вибери менший розмір або частоту кадрів.","Try a lower resolution or frame rate.","Попробуй уменьшить разрешение или частоту кадров.")
        case .output:tr("Не вдалося зберегти відео.","Could not save the video.","Не удалось сохранить видео.")
        case .aborted:tr("Зупинено","Stopped","Остановлено")
        case .project:tr("Пошкоджений проєкт.","Invalid movie project.","Файл видеопроекта повреждён.")
        case .source:tr("Вибери вихідне відео для цього проєкту.","Locate the original video.","Укажи исходное видео для этого проекта.")
        case .stream:tr("Потік запису зупинено.","Recording stream stopped.","Запись прервана.")
        case .lowDisk:tr("На диску залишилося мало місця.","Not enough free space.","Недостаточно свободного места.")
        case .timeout:tr("Перевір вільне місце та доступ до файлу.","Check free space and file access.","Проверь свободное место и доступ к файлу.")
        case .camera:tr("Камера недоступна.","Camera unavailable.","Камера недоступна.")
        case .microphoneLost:tr("Мікрофон від’єднано. Екран записано без зміни входу.",
                                "Microphone disconnected. Screen capture continued without switching inputs.",
                                "Микрофон отключился. Запись экрана продолжилась без смены входа.")
        case .microphone:tr("Мікрофон недоступний.","Microphone unavailable.","Микрофон недоступен.")
        }
    }
}

extension CMTime {
    static func film(_ seconds:Double) -> Self {
        CMTime(seconds:max(0,seconds),preferredTimescale:60000)
    }
}

struct FilmMovie {
    let asset:AVURLAsset
    let video:AVAssetTrack
    let tracks:[AVAssetTrack]
    let transform:CGAffineTransform
    /// Where the pictures end. The sound may go on.
    let end:Double
}

struct FilmSource {
    let url:URL
    let size:CGSize
    let duration:Double
    let fps:Double
    let movie:FilmMovie?
    let gif:[Double]
    var sounds:Int { movie?.tracks.count ?? 0 }
    var isGIF:Bool { !gif.isEmpty }
    var suggestedRate:Int { min(120,max(1,Int(fps.rounded()))) }
    func usesFractionalRate(_ rate:Int) -> Bool {
        !isGIF && [24,30,60,120].contains(rate) && abs(fps-Double(rate)*1000/1001) < 0.01
    }
    func rateLabel(_ rate:Int) -> String {
        usesFractionalRate(rate) ? String(format:"%.2f fps",Double(rate)*1000/1001):"\(rate) fps"
    }

    static func load(_ url:URL) async throws -> FilmSource {
        guard url.isFileURL,(try? url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true else { throw FilmError.input }
        if url.pathExtension.lowercased() == "gif" { return try readGIF(url) }
        let asset = AVURLAsset(url:url,options:[AVURLAssetPreferPreciseDurationAndTimingKey:true])
        guard let video = try await asset.loadTracks(withMediaType:.video).first else { throw FilmError.input }
        let audio = try await asset.loadTracks(withMediaType:.audio)
        let (raw,t,hz) = try await video.load(.naturalSize,.preferredTransform,.nominalFrameRate)
        let (shortest,range) = try await video.load(.minFrameDuration,.timeRange)
        let duration = try await asset.load(.duration).seconds
        let oriented = CGRect(origin:.zero,size:raw).applying(t).standardized.size
        guard duration.isFinite,duration > 0,duration < 172800,
              oriented.studioAllowed,raw.studioAllowed,audio.count <= 12 else { throw FilmError.input }
        let transform = CGAffineTransform(a:t.a,b:-t.b,c:-t.c,d:t.d,tx:0,ty:0)
        let movie = FilmMovie(asset:asset,video:video,tracks:audio,transform:transform,end:range.end.seconds)
        let average = hz.isFinite && hz > 0 ? min(240,Double(hz)):30
        // A calm screen gives few pictures, so their average isn't the rate of the film. The shortest one tells more.
        let peak = shortest.isNumeric && shortest.seconds > 0 ? max(30,1/shortest.seconds):30
        let uneven = average < 10 || shortest.isNumeric && shortest.seconds*average < 0.9
        let rate = uneven ? [30.0,50,60,120].min { abs($0-peak) < abs($1-peak) } ?? 30:average
        return .init(url:url,size:oriented,duration:duration,fps:rate,movie:movie,gif:[])
    }
    static func readGIF(_ url:URL) throws -> Self {
        guard let file = CGImageSourceCreateWithURL(url as CFURL,nil),CGImageSourceGetType(file) as String? == UTType.gif.identifier,
              let data = CGImageSourceCopyPropertiesAtIndex(file,0,nil) as? [CFString:Any],
              let w = data[kCGImagePropertyPixelWidth] as? Int,let h = data[kCGImagePropertyPixelHeight] as? Int,
              CGSize(width:w,height:h).studioAllowed else { throw FilmError.input }
        let count = CGImageSourceGetCount(file)
        guard count > 0,count <= 150_000 else { throw FilmError.input }
        var time = 0.0,starts = [Double]()
        for i in 0..<count {
            if i%100 == 0 { try Task.checkCancellation() }
            let info = CGImageSourceCopyPropertiesAtIndex(file,i,nil) as? [CFString:Any]
            let gif = info?[kCGImagePropertyGIFDictionary] as? [CFString:Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            starts.append(time);time += delay.isFinite && delay >= 0.01 ? min(delay,600):0.1
        }
        guard time < 172800 else { throw FilmError.input }
        return .init(url:url,size:.init(width:w,height:h),duration:time,fps:min(100,Double(count)/time),movie:nil,gif:starts)
    }
    func gifIndex(_ t:Double) -> Int {
        var lo = 0,hi = gif.count
        while lo < hi {
            let middle = (lo+hi)/2
            if gif[middle] <= t+0.0000001 { lo = middle+1 } else { hi = middle }
        }
        return max(0,lo-1)
    }
    func preview(at t:Double,side:Int = 0) async throws -> CGImage {
        let reader = try previewReader(side:side)
        return try await reader(t)
    }

    /// The timeline owns a single sequential reader. Publish the first frame
    /// immediately, then update the strip in small groups to limit UI work.
    func timelinePreviews(_ append:@MainActor ([CGImage])->Void) async {
        guard !Task.isCancelled,let reader = try? previewReader(side:144) else { return }
        let n = min(28,max(6,Int(ceil(duration*2))))
        var batch = [CGImage]()
        for i in 0..<n {
            guard !Task.isCancelled else { return }
            if let image = try? await reader(duration*(Double(i)+0.25)/Double(n)) {
                batch.append(image)
            }
            guard !Task.isCancelled else { return }
            if !batch.isEmpty && (i == 0 || batch.count == 4 || i == n-1) {
                await append(batch)
                batch.removeAll(keepingCapacity:true)
            }
        }
    }

    private func previewReader(side:Int) throws -> (Double) async throws -> CGImage {
        let end = max(0,duration-0.5/max(1,fps))
        if let movie {
            let generator = AVAssetImageGenerator(asset:movie.asset)
            generator.appliesPreferredTrackTransform = true
            if side > 0 { generator.maximumSize = CGSize(width:side,height:side) }
            let before = CMTime.film(max(0.1,1.1/max(1,fps)))
            let after = CMTime.film(0.51/max(1,fps))
            generator.requestedTimeToleranceAfter = after
            generator.requestedTimeToleranceBefore = before
            return { t in
                let requested = CMTime.film(max(0,min(t,end)))
                do { return try await generator.image(at:requested).image }
                catch {
                    try Task.checkCancellation()
                    generator.requestedTimeToleranceBefore = .positiveInfinity
                    generator.requestedTimeToleranceAfter = .positiveInfinity
                    defer {
                        generator.requestedTimeToleranceBefore = before
                        generator.requestedTimeToleranceAfter = after
                    }
                    return try await generator.image(at:requested).image
                }
            }
        }
        guard let file = CGImageSourceCreateWithURL(url as CFURL,nil) else { throw FilmError.input }
        var previous:(index:Int,image:CGImage)?
        return { t in
            let index = gifIndex(max(0,min(t,end)))
            if let previous,previous.index == index { return previous.image }
            let photo = try image(in:file,index:index,side:side)
            previous = (index,photo)
            return photo
        }
    }
    func image(in file:CGImageSource,index:Int,side:Int = 0) throws -> CGImage {
        guard (0..<CGImageSourceGetCount(file)).contains(index) else { throw FilmError.empty }
        if side > 0,let image = CGImageSourceCreateThumbnailAtIndex(file,index,
            [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:side,
             kCGImageSourceShouldCacheImmediately:true] as CFDictionary) { return image }
        guard let frame = CGImageSourceCreateImageAtIndex(file,index,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else { throw FilmError.empty }
        return frame
    }
}

/// Single pass, one-frame lookahead. No seeking or image-generator round
/// trips inside the export loop. Static frames and freeze holds are reused.
final class FilmReadHead {
    let source:FilmSource
    private var reader:AVAssetReader?
    private var output:AVAssetReaderTrackOutput?
    private var next:CMSampleBuffer?
    private var current:CMSampleBuffer?
    private var image:CGImage?
    private var gifSource:CGImageSource?
    private var index = -1
    init(_ source:FilmSource,from start:Double = 0) throws {
        self.source = source
        guard let movie = source.movie else {
            guard let file = CGImageSourceCreateWithURL(source.url as CFURL,nil) else { throw FilmError.input }
            gifSource = file;return
        }
        let read = try AVAssetReader(asset:movie.asset)
        let out = AVAssetReaderTrackOutput(track:movie.video,outputSettings:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]])
        out.alwaysCopiesSampleData = false
        guard read.canAdd(out) else { throw FilmError.input }
        read.add(out)
        if start > 0.6 {
            let position = max(0,min(start,source.duration,movie.end)-0.6)
            read.timeRange = .init(start:.film(position),duration:.film(source.duration-position))
        }
        guard read.startReading() else { throw read.error ?? FilmError.input }
        reader = read;output = out
        next = out.copyNextSampleBuffer()
        guard next != nil else { throw read.error ?? FilmError.empty }
    }
    deinit { if reader?.status == .reading { reader?.cancelReading() } }
    func picture(at time:Double) throws -> CGImage {
        if let file = gifSource {
            let key = source.gifIndex(time)
            if index == key,let image { return image }
            let picture = try source.image(in:file,index:key)
            index = key;image = picture;return picture
        }
        guard let output,let movie = source.movie else { throw FilmError.input }
        while let sample = next,current == nil || sample.presentationTimeStamp.seconds <= time+0.00001 {
            try Task.checkCancellation()
            current = sample
            image = nil
            next = output.copyNextSampleBuffer()
        }
        if reader?.status == .failed { throw reader?.error ?? FilmError.input }
        if let image { return image }
        guard let buffer = current?.imageBuffer else { throw FilmError.empty }
        let ci = CIImage(cvPixelBuffer:buffer).transformed(by:movie.transform)
        guard let picture = StudioRaster.ciImage(ci,bounds:ci.extent) else { throw FilmError.empty }
        image = picture;return picture
    }
}
