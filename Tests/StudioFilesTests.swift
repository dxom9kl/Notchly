import AppKit

@main @MainActor
struct StudioFilesTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NotchlyPhotos-\(UUID())",isDirectory:true)
        let fm = FileManager.default
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:root) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let paths = StudioLibraryPaths(root:root.appendingPathComponent("history"))
        let vault = StudioVault(paths)
        let c = StudioRaster.context(.init(width:640,height:480))!
        c.setFillColor(StudioRaster.color(0xff0000));c.fill(.init(x:0,y:0,width:640,height:480))
        let image = c.makeImage()!
        let doc = StudioDocument(image:image,name:"Test project",scale:2)
        doc.add(image)
        var label = StudioLayer(.text,.init(x:200,y:312,width:280,height:132))
        label.text = "Test 🪩"
        doc.mutate { $0.layers.append(label) }
        let scene = StudioSnapshot(doc)
        let archive = try scene.archive()
        let roundTrip = try StudioSnapshot.decode(archive)
        precondition(roundTrip.page == doc.page && roundTrip.source.assets.count == 1 && roundTrip.name == doc.name)
        do { _ = try StudioSnapshot.decode(archive.prefix(80));preconditionFailure() } catch StudioFailure.corrupt {}
        let output = try roundTrip.render()
        let standard = try roundTrip.render(standard:true)
        precondition(standard.image.width == 320 && standard.image.height == 240 && standard.scale == 1)
        // Repeated pastes use the same timestamp down to the second. Preserve
        // every image, including repeated copies of the same pixels.
        let pasted = root.appendingPathComponent("Pasted",isDirectory:true)
        let pasteStem = StudioNaming.base(StudioNaming.photo,name:"Picture",date:Date(timeIntervalSince1970:42))
        let originals = try [output,standard,output].map { try $0.encode(.png,quality:1) }
        let copies = try originals.map { try StudioNaming.write($0,folder:pasted,stem:pasteStem,ext:"png") }
        let restored = try copies.map { try Data(contentsOf:$0) }
        let names = try fm.contentsOfDirectory(atPath:pasted.path)
        precondition(names.count == 3 && restored == originals)
        precondition(copies.map(\.lastPathComponent) == [""," 2"," 3"].map { pasteStem+$0+".png" })
        print("PASS — same-second picture pastes preserve all originals")
        let stem = StudioNaming.base("{name}/{date} {unknown}: {app}",name:"../bad\nname",app:"omit-this",includeApp:false)
        precondition(!stem.contains("/") && !stem.contains(":") && !stem.contains("omit-this") && !stem.contains("unknown"))
        let url = try StudioNaming.write(archive,folder:root,stem:stem,ext:StudioSnapshot.ext)
        let second = try StudioNaming.write(archive,folder:root,stem:stem,ext:StudioSnapshot.ext)
        precondition(url != second && url.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL)
        let target = root.appendingPathComponent("missing.png")
        let soft = root.appendingPathComponent("Taken.png")
        try fm.createSymbolicLink(at:soft,withDestinationURL:target)
        let collision = try StudioNaming.write(Data([42]),folder:root,stem:"Taken",ext:"png")
        let link = try fm.destinationOfSymbolicLink(atPath:soft.path)
        precondition(collision.lastPathComponent == "Taken 2.png" && link == target.path && !fm.fileExists(atPath:target.path))
        let local = try StudioSnapshot.open(second)
        precondition(local.page == doc.page)
        let zero = try await vault.store(scene,output:output,limit:0,editable:true)
        precondition(zero == nil && !fm.fileExists(atPath:paths.root.path))
        let initial = try await vault.store(scene,output:output,limit:1,editable:true)!
        let opened = try await vault.open(initial)
        precondition(opened.page == doc.page && initial.editable)
        let older = paths.project(initial.generation)
        precondition(fm.fileExists(atPath:older.path))
        // Simulate a volume filling between writing both assets and
        // committing a replacement record. The previous row must survive.
        let bytesBefore = try Data(contentsOf:paths.record(initial.id))
        let noRoom = StudioVault(paths,commit:{ bytes,url in
            let next = try JSONDecoder().decode(StudioRecord.self,from:bytes)
            precondition(FileManager.default.fileExists(atPath:paths.preview(next).path))
            precondition(FileManager.default.fileExists(atPath:paths.project(next.generation).path))
            precondition(url.lastPathComponent == initial.id.uuidString+".json")
            throw CocoaError(.fileWriteOutOfSpace)
        })
        do {
            _ = try await noRoom.store(scene,output:output,limit:1,editable:true,replacing:initial.id)
            preconditionFailure("Reported success for failed metadata")
        } catch let error as CocoaError { precondition(error.code == .fileWriteOutOfSpace) }
        let afterFailure = try Data(contentsOf:paths.record(initial.id))
        let kept = await vault.items()
        precondition(kept == [initial] && bytesBefore == afterFailure)
        for sub in ["Photos","Projects","Items"] {
            let results = try fm.contentsOfDirectory(atPath:paths.root.appendingPathComponent(sub).path)
            precondition(results.count == 1)
        }
        let cancelled = Task { @MainActor in
            try await vault.store(scene,output:output,limit:1,editable:true,replacing:initial.id)
        }
        cancelled.cancel()
        do { _ = try await cancelled.value;preconditionFailure() } catch is CancellationError {}
        let surviving = await vault.items()
        precondition(surviving == kept)
        let batch = root.appendingPathComponent("concurrent")
        try await withThrowingTaskGroup(of:(Int,URL).self) { group in
            for index in 0..<16 {
                group.addTask {
                    let file = try StudioNaming.write(Data([UInt8(index)]),folder:batch,stem:"Shot",ext:"png")
                    return (index,file)
                }
            }
            var seen = Set<URL>()
            for try await (index,file) in group {
                let bytes = try Data(contentsOf:file)
                precondition(seen.insert(file).inserted && bytes == Data([UInt8(index)]))
            }
            precondition(seen.count == 16)
        }
        let leftovers = try fm.contentsOfDirectory(atPath:batch.path)
        precondition(leftovers.count == 16 && !leftovers.contains(where:{ $0.hasPrefix(".notchly-") }))
        print("PASS — interrupted revision, cancelled write and 16 competing destinations")
        let cover = StudioLayer(.redact,.init(x:10,y:10,width:152,height:140))
        doc.mutate { $0.layers.append(cover) }
        let censored = StudioSnapshot(doc)
        let flat = try censored.render().preparingPNG(if:true)
        let clip = try flat.clipboard(.jpeg,quality:0.88)
        precondition(flat.preparedPNG == clip.png && flat.pixelsOnly.preparedPNG == nil)
        let png = try flat.encode(.png,quality:0.2)
        precondition(png == clip.png)
        precondition(clip.place(on:board))
        precondition(board.types?.contains(.png) == true && board.types?.contains(.tiff) == true)
        for (key,data) in clip.types {
            precondition(!key.contains(StudioSnapshot.ext))
            let cg = StudioRaster.image(data)!
            let rgb = StudioRaster.sample(cg,at:.init(x:68,y:65))!
            precondition(rgb >> 16 < 68)
        }
        let revised = try await vault.store(censored,output:flat,limit:10,editable:true,replacing:initial.id)!
        let preview = try Data(contentsOf:paths.preview(revised))
        precondition(preview == clip.png)
        precondition(!fm.fileExists(atPath:older.path) && !revised.editable && revised.id == initial.id)
        let again = try await vault.open(initial)
        precondition(again.page.layers.isEmpty && again.source.assets.isEmpty)
        precondition(StudioRaster.sample(again.source.image,at:.init(x:68,y:65)) == cover.style.color)
        let damaged = try await vault.store(scene,output:output,limit:2,editable:true)!
        try Data("broken".utf8).write(to:paths.project(damaged.generation))
        let recovered = try await vault.open(damaged)
        precondition(recovered.page.layers.isEmpty)
        let copy = try await vault.store(scene,output:output,limit:2,editable:false)!
        let rows = await vault.items()
        precondition(rows.count == 2 && !rows.contains { $0.id == initial.id })
        let media = root.appendingPathComponent("Movie.mp4")
        try Data("external".utf8).write(to:media)
        let movie = try await vault.movie(media,poster:image,kind:.movie,limit:-1)!
        let same = try await vault.movie(media,poster:image,kind:.movie,limit:-1)!
        precondition(movie.id == same.id)
        let bad = paths.record(damaged.id)
        try Data("damaged".utf8).write(to:bad)
        let good = await vault.items()
        precondition(good.count == 2 && good.contains(copy))
        try await vault.clear()
        let after = await vault.items()
        precondition(after.isEmpty && fm.fileExists(atPath:media.path) && fm.fileExists(atPath:second.path))
        await vault.cleanOrphans(before:.distantFuture)
        precondition(!fm.fileExists(atPath:paths.render(damaged.generation).path))
        print("StudioFilesTests passed: atomic files, layering, scale, flattened clipboard, revision recovery, history and retention")
    }
}
