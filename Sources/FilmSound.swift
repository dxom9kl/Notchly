import Foundation
import AVFoundation

/// Source tracks can begin late (e.g. a microphone becoming ready), or end
/// early. Audio gaps and freeze frames are empty ranges on the output clock.
struct FilmSound {
    let composition:AVMutableComposition
    let channels:[AVMutableCompositionTrack]
    let levels:[Float]
    static let pcm:[String:Any] = [
        AVFormatIDKey:kAudioFormatLinearPCM,AVNumberOfChannelsKey:2,AVSampleRateKey:48000,
        AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false
    ]
    static let aac:[String:Any] = [
        AVFormatIDKey:kAudioFormatMPEG4AAC,AVNumberOfChannelsKey:2,AVSampleRateKey:48000,AVEncoderBitRateKey:192000
    ]
    static func prepare(_ source:FilmSource,_ edit:FilmEdit,_ timeline:FilmTimeline) async throws -> Self? {
        guard let movie = source.movie,!movie.tracks.isEmpty else { return nil }
        let comp = AVMutableComposition()
        var channels = [AVMutableCompositionTrack](),levels = [Float]()
        for (i,original) in movie.tracks.enumerated() {
            let level = edit.style.volumes.indices.contains(i) ? edit.style.volumes[i]:1
            guard level > 0 else { continue }
            let bounds = try await original.load(.timeRange)
            guard let track = comp.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else { throw FilmError.format }
            var end = CMTime.zero
            for piece in timeline.pieces where !piece.hold {
                try Task.checkCancellation()
                let a = max(piece.start,bounds.start.seconds),b = min(piece.end,bounds.end.seconds)
                guard b > a else { continue }
                let position = CMTimeMaximum(end,.film(piece.output+(a-piece.start)/piece.rate))
                let stop = CMTime.film(piece.output+(b-piece.start)/piece.rate)
                let from = CMTimeMaximum(.film(a),bounds.start),to = CMTimeMinimum(.film(b),bounds.end)
                guard stop > position,from < to else { continue }
                let clip = CMTimeRange(start:from,end:to)
                if position > end { track.insertEmptyTimeRange(.init(start:end,end:position)) }
                try track.insertTimeRange(clip,of:original,at:position)
                if abs(piece.rate-1) > 0.00001 {
                    track.scaleTimeRange(.init(start:position,duration:clip.duration),toDuration:stop-position)
                }
                end = stop
            }
            if end > .zero {
                if CMTime.film(timeline.duration) > end {
                    track.insertEmptyTimeRange(.init(start:end,end:.film(timeline.duration)))
                }
                channels.append(track);levels.append(Float(min(1,level)))
            } else { comp.removeTrack(track) }
        }
        return channels.isEmpty ? nil:.init(composition:comp,channels:channels,levels:levels)
    }
    func mix(_ group:[Int]) -> AVAudioMix {
        let mix = AVMutableAudioMix()
        mix.inputParameters = group.map { i in
            let level = AVMutableAudioMixInputParameters(track:channels[i])
            level.setVolume(levels[i],at:.zero)
            level.audioTimePitchAlgorithm = .spectral
            return level
        }
        return mix
    }
    func read(_ group:[Int]) throws -> (AVAssetReader,AVAssetReaderAudioMixOutput) {
        let reader = try AVAssetReader(asset:composition)
        let out = AVAssetReaderAudioMixOutput(audioTracks:group.map { channels[$0] },audioSettings:Self.pcm)
        out.audioMix = mix(group)
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { throw FilmError.format }
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? FilmError.input }
        return (reader,out)
    }
    func attach(to writer:AVAssetWriter,mixed:Bool) throws -> [FilmSoundRead] {
        let groups = mixed ? [Array(channels.indices)]:channels.indices.map { [$0] }
        return try groups.map { group in
            let input = AVAssetWriterInput(mediaType:.audio,outputSettings:Self.aac)
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else { throw FilmError.format }
            writer.add(input)
            let (reader,out) = try read(group)
            return FilmSoundRead(reader:reader,output:out,input:input)
        }
    }

    static func waveform(_ movie:FilmMovie,duration:Double,bins:Int = 320) -> [CGFloat] {
        guard duration > 0,bins > 0,!movie.tracks.isEmpty,let reader = try? AVAssetReader(asset:movie.asset) else { return [] }
        let out = AVAssetReaderAudioMixOutput(audioTracks:movie.tracks,audioSettings:pcm)
        guard reader.canAdd(out) else { return [] }
        reader.add(out)
        guard reader.startReading() else { return [] }
        var buckets = [CGFloat](repeating:0,count:bins)
        while let sample = out.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading();return [] }
            guard let buffer = sample.dataBuffer else { continue }
            var bytes = 0,ptr:UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(buffer,atOffset:0,lengthAtOffsetOut:&bytes,totalLengthOut:nil,dataPointerOut:&ptr) == 0,
                  let ptr,bytes > 0 else { continue }
            let words = UnsafeRawPointer(ptr).assumingMemoryBound(to:Int16.self)
            let t = sample.presentationTimeStamp.seconds
            guard t.isFinite else { continue }
            for i in stride(from:0,to:bytes/2,by:16) {
                let index = min(bins-1,max(0,Int((t+Double(i)/96000)/duration*Double(bins))))
                buckets[index] = max(buckets[index],CGFloat(abs(Int(words[i])))/32768)
            }
        }
        return buckets.map { sqrt($0) }
    }
}

final class FilmSoundRead {
    let reader:AVAssetReader
    let output:AVAssetReaderAudioMixOutput
    let input:AVAssetWriterInput
    private var sample:CMSampleBuffer?
    private(set) var done = false
    init(reader:AVAssetReader,output:AVAssetReaderAudioMixOutput,input:AVAssetWriterInput) {
        self.reader = reader;self.output = output;self.input = input
    }
    deinit { if reader.status == .reading { reader.cancelReading() } }
    @discardableResult func pump(through limit:Double) throws -> Bool {
        var packets = 0
        while !done,input.isReadyForMoreMediaData,packets < 4 {
            try Task.checkCancellation()
            if sample == nil { sample = output.copyNextSampleBuffer() }
            guard let sample else {
                guard reader.status != .failed else { throw reader.error ?? FilmError.input }
                input.markAsFinished();done = true;return true
            }
            if sample.presentationTimeStamp.seconds > limit { return packets > 0 }
            guard input.append(sample) else { throw FilmError.output }
            self.sample = nil;packets += 1
        }
        return packets > 0
    }
}
