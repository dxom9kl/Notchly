import Foundation

@main struct SmartShelfTests {
    static func main() {
        let root = URL(fileURLWithPath:"/invalid/shelf-fixtures",isDirectory:true)
        let files = ["Notes.PDF","notes 2.pdf","Фото ночи.JPG","Live.mov","clip.m4a","docs.zip","build.abcxyz"]
            .map { root.appendingPathComponent($0,isDirectory:false) } + [root.appendingPathComponent("Folder.mov",isDirectory:true)]
        let pin:Set<String> = [files[1].path,files[4].path]
        let downloaded:Set<String> = [files[0].path,files[1].path,files[2].path]
        func list(_ group:SmartShelf.Group,_ text:String = "") -> [URL] {
            SmartShelf(group:group,query:text).visible(files,pinned:pin,downloads:downloaded)
        }
        precondition(list(.all).prefix(2) == [files[1],files[4]])
        precondition(list(.pinned) == [files[1],files[4]])
        precondition(list(.documents) == [files[1],files[0]])
        precondition(list(.all," PDF   2 ") == [files[1]])
        precondition(list(.downloads) == [files[1],files[0],files[2]])
        precondition(list(.images,"ноЧи фо") == [files[2]])
        precondition(list(.pinned,"jpg").isEmpty)
        precondition(list(.media) == [files[4],files[3]])
        precondition(list(.archives) == [files[5]])
        precondition(list(.other) == [files[6]])
        precondition(list(.folders) == [files[7]])
        precondition(SmartShelf.range(in:list(.media),anchor:files[3],end:files[4]) == [files[3],files[4]])
        precondition(SmartShelf.range(in:list(.media),anchor:files[2],end:files[4]) == [files[4]])
        precondition(SmartShelf.range(in:list(.media),anchor:files[4],end:files[2]).isEmpty)
        precondition(!SmartShelf(group:.pinned).showsTransfers && SmartShelf(group:.downloads).showsTransfers)
        print("SmartShelfTests passed: nine groups, stable pins, localized filename matching and selection bounds")
    }
}
