import AppKit
import AVFoundation
import Speech

struct FilmWord:Sendable {
    let text:String
    let start:Double
    let length:Double
    static func captions(_ words:[FilmWord],duration:Double,spaces:Bool = true) -> [FilmBlock] {
        guard duration.isFinite,duration > 0 else { return [] }
        var out = [FilmBlock]()
        var buffer = "",begin = 0.0,end = 0.0
        func emit(until upper:Double) {
            guard !buffer.isEmpty,begin < duration,upper>begin,out.count<10000 else { return }
            var row = FilmBlock(.caption,at:begin,duration:duration)
            row.start = begin
            row.end = min(duration,min(upper,max(end+0.18,begin+0.78)))
            row.content = buffer
            if row.valid(duration) { out.append(row) }
            buffer = ""
        }
        for word in words {
            let value = word.text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !value.isEmpty,word.start.isFinite,word.length.isFinite,word.start >= 0,
                  word.start<duration,word.length >= 0 else { continue }
            if !buffer.isEmpty && (word.start-end>0.68 || word.start-begin>4.25 || buffer.count+value.count>54 ||
                                   ".!?…。！？".contains(buffer.last ?? " ")) {
                emit(until:word.start)
            }
            if buffer.isEmpty { begin = word.start }
            if !buffer.isEmpty && spaces && !",.?!:;".contains(value.first ?? " ") { buffer.append(" ") }
            buffer += value
            end = word.start+word.length
        }
        emit(until:duration)
        return out
    }
}

enum FilmSpeechIssue:LocalizedError {
    case unsupported,permission,empty,timedOut
    var errorDescription:String? {
        switch self {
        case .unsupported:tr("Локальне розпізнавання для цієї мови недоступне.",
                             "On-device speech recognition is unavailable for this language.",
                             "Распознавание на этом Mac недоступно для выбранного языка.")
        case .permission:tr("Увімкни розпізнавання мовлення у Системних параметрах.",
                            "Allow Speech Recognition in System Settings.",
                            "Разреши распознавание речи в Системных настройках.")
        case .empty:tr("Мовлення не виявлено.","No speech found.","Речь не найдена.")
        case .timedOut:tr("Розпізнавання не відповідає.","Speech recognition timed out.","Распознавание не отвечает.")
        }
    }
}

/// Short, bounded, mono PCM ranges. Only selected audio tracks are read.
/// Silent spans do not enter the recognizer. No intermediate audio files.
private enum FilmVoice {
    static func segment(_ movie:FilmMovie,tracks:[Int],from start:Double,until end:Double) throws -> AVAudioPCMBuffer? {
        let rate = 16000
        let settings:[String:Any] = [
            AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:rate,AVNumberOfChannelsKey:1,AVLinearPCMBitDepthKey:16,
            AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false
        ]
        let selected = tracks.compactMap { movie.tracks.indices.contains($0) ? movie.tracks[$0]:nil }
        guard !selected.isEmpty else { return nil }
        let reader = try AVAssetReader(asset:movie.asset)
        let out = AVAssetReaderAudioMixOutput(audioTracks:selected,audioSettings:settings)
        guard reader.canAdd(out) else { throw FilmError.input }
        reader.add(out)
        reader.timeRange = .init(start:.film(start),duration:.film(end-start))
        guard reader.startReading() else { throw reader.error ?? FilmError.input }
        defer { if reader.status == .reading { reader.cancelReading() } }
        let length = Int(ceil((end-start)*Double(rate)))
        guard length > 0,length <= rate*50,
              let format = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:Double(rate),channels:1,interleaved:true),
              let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(length)),
              let signal = buffer.int16ChannelData?.pointee else { throw FilmError.input }
        buffer.frameLength = AVAudioFrameCount(length)
        signal.update(repeating:0,count:length)
        while let sample = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let time = sample.presentationTimeStamp.seconds
            guard let data = sample.dataBuffer,time.isFinite,abs(time-start)<52 else { continue }
            let index = Int(((time-start)*Double(rate)).rounded())
            let available = CMBlockBufferGetDataLength(data)/2
            let base = max(0,index),skip = max(0,-index)
            let count = min(available-skip,length-base)
            guard count>0 else { continue }
            guard CMBlockBufferCopyDataBytes(data,atOffset:skip*2,dataLength:count*2,destination:signal.advanced(by:base)) == noErr
            else { throw FilmError.input }
        }
        if reader.status == .failed { throw reader.error ?? FilmError.input }
        return stride(from:0,to:length,by:8).contains { abs(Int(signal[$0]))>41 } ? buffer:nil
    }
}

@MainActor
private final class FilmRecognition {
    private var reply:CheckedContinuation<[FilmWord],Error>?
    private var request:SFSpeechRecognitionTask?
    private var timer:Task<Void,Never>?
    private func finish(_ result:Result<[FilmWord],Error>) {
        guard let reply else { return }
        self.reply = nil
        timer?.cancel();timer = nil
        if case .failure = result { request?.cancel() }
        request = nil
        reply.resume(with:result)
    }
    func segment(_ pcm:AVAudioPCMBuffer,start:Double,with recognizer:SFSpeechRecognizer) async throws -> [FilmWord] {
        guard recognizer.supportsOnDeviceRecognition else { throw FilmSpeechIssue.unsupported }
        let audio = SFSpeechAudioBufferRecognitionRequest()
        audio.requiresOnDeviceRecognition = true
        audio.shouldReportPartialResults = false
        audio.addsPunctuation = true
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                reply = continuation
                timer = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for:.seconds(80)) } catch { return }
                    self?.finish(.failure(FilmSpeechIssue.timedOut))
                }
                request = recognizer.recognitionTask(with:audio) { [weak self] result,error in
                    if let result,result.isFinal {
                        let words = result.bestTranscription.segments.map {
                            FilmWord(text:$0.substring,start:start+$0.timestamp,length:$0.duration)
                        }
                        Task { @MainActor in self?.finish(.success(words)) }
                    } else if let error {
                        Task { @MainActor in self?.finish(.failure(error)) }
                    }
                }
                audio.append(pcm)
                audio.endAudio()
            }
        } onCancel:{
            Task { @MainActor [weak self] in self?.finish(.failure(CancellationError())) }
        }
    }
}

extension FilmDocument {
    func transcribe() {
        guard !busy,let movie = source.movie,!movie.tracks.isEmpty else { return }
        let tracks = movie.tracks.indices.filter { !edit.style.volumes.indices.contains($0) || edit.style.volumes[$0]>0 }
        guard !tracks.isEmpty else { note(FilmSpeechIssue.empty.localizedDescription,error:true);return }
        let language = Locale(identifier:speechLanguage)
        transport.stop()
        recognizing = true
        processing = tr("Розпізнавання мовлення","Recognizing speech","Распознавание речи")
        speechJob = Task { @MainActor [self] in
            defer { recognizing = false;progress = nil;processing = nil;speechJob = nil;cancelWork = {} }
            do {
                guard let recognizer = SFSpeechRecognizer(locale:language),recognizer.supportsOnDeviceRecognition else {
                    throw FilmSpeechIssue.unsupported
                }
                let state = await withCheckedContinuation { done in
                    SFSpeechRecognizer.requestAuthorization { done.resume(returning:$0) }
                }
                try Task.checkCancellation()
                guard state == .authorized else { throw FilmSpeechIssue.permission }
                var words = [FilmWord]()
                for from in stride(from:0.0,to:duration,by:43) {
                    try Task.checkCancellation()
                    progress = from/duration
                    let until = min(duration,from+43)
                    let work = Task.detached(priority:.userInitiated) {
                        try FilmVoice.segment(movie,tracks:tracks,from:from,until:until)
                    }
                    let buffer = try await withTaskCancellationHandler { try await work.value } onCancel:{ work.cancel() }
                    guard let buffer else { continue }
                    do { words += try await FilmRecognition().segment(buffer,start:from,with:recognizer) }
                    // Music or noise without a word is an error for macOS. The other parts still count.
                    catch where (error as NSError).domain == "kAFAssistantErrorDomain" && (error as NSError).code == 1110 { continue }
                    if words.count>100_000 { throw FilmError.project }
                }
                try Task.checkCancellation()
                let needsSpaces = !["ja","zh","th"].contains(language.language.languageCode?.identifier ?? "")
                let rows = FilmWord.captions(words,duration:duration,spaces:needsSpaces)
                guard !rows.isEmpty else { throw FilmSpeechIssue.empty }
                recognizing = false
                replaceCaptions(rows)
            } catch is CancellationError {}
            catch { note(error.localizedDescription,error:true) }
        }
        cancelWork = { [weak self] in self?.speechJob?.cancel() }
    }
}
