import AppKit
import ScreenCaptureKit
import Vision

/// A display as it looked when the shortcut was pressed. Choosing a part of it takes time, and meanwhile nothing moves.
struct FrozenScreen {
    struct Window: Equatable {
        let id: CGWindowID
        /// In points from the upper left corner of the display.
        let frame: CGRect
        let app: String
        var pid:pid_t = 0
        var clipped = false
        var transient = false
        var canIsolate:Bool { pid > 0 && !transient && !clipped }
        func matches(_ process:pid_t?,size:CGSize) -> Bool {
            canIsolate && pid == process && abs(frame.width-size.width) < 1 && abs(frame.height-size.height) < 1
        }
    }
    let image: CGImage
    /// Where the display is, in the coordinates of AppKit.
    let frame: CGRect
    /// The windows on it, the front one first.
    var windows: [Window] = []
    /// The size of the camera cutout, zero without one.
    var camera = CGSize.zero
    var displayID:CGDirectDisplayID = 0
}

/// Where pictures of the screen come from. Checks bring their own.
struct ShotSource {
    var allowed: () -> Bool = CGPreflightScreenCaptureAccess
    /// Asks macOS for the permission. The first time a dialog appears, later nothing does.
    var ask: () -> Bool = CGRequestScreenCaptureAccess
    var freeze: @MainActor (_ without: Set<CGWindowID>) async throws -> [FrozenScreen] = ScreenShooter.freeze
    var configured: (@MainActor (Set<CGWindowID>,Bool,Bool) async throws -> [FrozenScreen])?
    /// One window alone, with its round corners and without anything that lies above it.
    var window: (FrozenScreen.Window) async -> CGImage? = ScreenShooter.window
    var words: (CGImage) async -> String = TextReader.words
}

/// Takes pictures with ScreenCaptureKit. They stay in the memory of Notchly until somebody keeps one.
enum ScreenShooter {
    @MainActor static func freeze(without hidden: Set<CGWindowID>) async throws -> [FrozenScreen] {
        try await freeze(without:hidden,cursor:false,desktop:true)
    }

    @MainActor static func freeze(without hidden:Set<CGWindowID>,cursor:Bool,desktop:Bool) async throws -> [FrozenScreen] {
        let windows = windowList(CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
        let screens = NSScreen.screens, top = screens.first?.frame.maxY ?? 0
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let left = content.windows.filter { window in
            if hidden.contains(window.windowID) { return true }
            return !desktop && window.owningApplication?.bundleIdentifier == "com.apple.finder" && window.windowLayer < 0
        }
        return try await withThrowingTaskGroup(of: (Int, FrozenScreen).self) { group in
            for (index, screen) in screens.enumerated() {
                guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                      let display = content.displays.first(where: { $0.displayID == id }) else { continue }
                let frame = screen.frame, area = CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
                let near = windows.filter { $0.frame.intersects(area) }
                    .map { FrozenScreen.Window(id: $0.id, frame: $0.frame.offsetBy(dx: -area.minX, dy: -area.minY).intersection(CGRect(origin: .zero, size: area.size)), app: $0.app,pid:$0.pid,clipped:!area.contains($0.frame),transient:$0.transient) }
                var camera = CGSize.zero
                if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 {
                    camera = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
                }
                let filter = SCContentFilter(display: display, excludingWindows: left)
                group.addTask { [camera] in
                    let config = setup(filter,frame.size)
                    config.showsCursor = cursor
                    let image = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
                    return (index, FrozenScreen(image: image, frame: frame, windows: near, camera: camera,displayID:id))
                }
            }
            var result: [(Int, FrozenScreen)] = []
            for try await screen in group { result.append(screen) }
            return result.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private static func setup(_ filter: SCContentFilter, _ size: CGSize) -> SCStreamConfiguration {
        let setup = SCStreamConfiguration(), scale = CGFloat(filter.pointPixelScale)
        setup.width = Int((size.width * scale).rounded())
        setup.height = Int((size.height * scale).rounded())
        setup.showsCursor = false
        setup.captureResolution = .best
        // The colors that every other app and website understands.
        setup.colorSpaceName = CGColorSpace.sRGB
        return setup
    }

    static func window(_ target:FrozenScreen.Window) async -> CGImage? {
        guard target.canIsolate,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let window = content.windows.first(where: { $0.windowID == target.id }),
              target.matches(window.owningApplication?.processID,size:window.frame.size) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window), setup = setup(filter, window.frame.size)
        setup.ignoreShadowsSingleWindow = true
        setup.shouldBeOpaque = false
        setup.backgroundColor = .clear
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: setup)
    }

    /// Windows that somebody can mean with a click, in points from the upper left corner of the first display.
    static func windowList(_ list: [[String: Any]], own: pid_t = getpid()) -> [FrozenScreen.Window] {
        list.compactMap { window in
            let app = window[kCGWindowOwnerName as String] as? String ?? ""
            let spotlight = app == "Spotlight" || app == "Spotlight UI"
            guard let id = window[kCGWindowNumber as String] as? CGWindowID, let layer = window[kCGWindowLayer as String] as? Int,
                  // Ordinary and floating windows, dialogs and open menus. The menu bar and the Dock are layers over the whole display.
                  (0 ... 19).contains(layer) || layer == 101 || (spotlight && layer >= 0), window[kCGWindowOwnerPID as String] as? pid_t != own,
                  window[kCGWindowAlpha as String] as? Double ?? 1 > 0.1,
                  let frame = (window[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
                  frame.width >= 40, frame.height >= 24 else { return nil }
            // A menu can disappear as soon as the picker takes focus.
            // Keep the frozen pixels for overlays, even if macOS reuses the ID.
            return FrozenScreen.Window(id:id,frame:frame,app:app,pid:window[kCGWindowOwnerPID as String] as? pid_t ?? 0,
                                       transient:layer != 0 || spotlight)
        }
    }

    /// Reads the text in a picture. That happens on this Mac.
    static func words(_ image: CGImage) async -> String {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            let known = (try? request.supportedRecognitionLanguages()) ?? []
            request.recognitionLanguages = ["uk-UA", "en-US", "ru-RU"].filter(known.contains)
            try? VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }
}

/// Reads text in a program of its own. The models that macOS needs for it would stay in the memory of Notchly until it quits, 140 MB for a few words.
/// The program is Notchly itself, started once more without windows and only for this one picture.
enum TextReader {
    static let flag = "--read-text"
    /// Half a second is normal. Whoever needs that much longer is stuck.
    private static let limit = 20.0

    static func words(_ image: CGImage) async -> String {
        guard let picture = await Shots.png(image, scale: 2), let program = Bundle.main.executableURL,
              let answer = await Task.detached(priority: .userInitiated, operation: { ask(program, picture) }).value else { return await ScreenShooter.words(image) }
        return answer
    }

    /// Nil if the program couldn't do its work.
    private static func ask(_ program: URL, _ picture: Data) -> String? {
        let helper = Process(), input = Pipe(), output = Pipe()
        helper.executableURL = program
        helper.arguments = [flag]
        (helper.standardInput, helper.standardOutput, helper.standardError) = (input, output, FileHandle.nullDevice)
        guard (try? helper.run()) != nil else { return nil }
        // Nothing may stay behind and keep the Mac busy.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + limit) { if helper.isRunning { helper.terminate() } }
        // A helper that has already gone must not take Notchly with it.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? input.fileHandleForWriting.write(contentsOf: picture)
        try? input.fileHandleForWriting.close()
        let answer = output.fileHandleForReading.readDataToEndOfFile()
        helper.waitUntilExit()
        return helper.terminationStatus == 0 ? String(decoding: answer, as: UTF8.self) : nil
    }

    /// What the program does: a picture comes in, its words go out.
    static func run() -> Never {
        let reply = VisionReply.open()
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { exit(1) }
        Task.detached {
            reply.write(Data(await ScreenShooter.words(image).utf8))
            exit(0)
        }
        dispatchMain()
    }
}
