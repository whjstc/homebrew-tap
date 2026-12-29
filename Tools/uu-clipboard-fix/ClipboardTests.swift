import AppKit

@main
struct ClipboardTests {
    @MainActor
    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .resolvingSymlinksInPath()
        let client = root.appendingPathComponent("com.netease.uuremote/Clipboard")
        let server = root.appendingPathComponent("com.netease.uuremote.server/Clipboard")
        try files.createDirectory(at: client, withIntermediateDirectories: true)
        try files.createDirectory(at: server, withIntermediateDirectories: true)
        defer { try! files.removeItem(at: root) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let fix = ClipboardFix(board: board, applicationSupport: root)

        let placeholder = server.appendingPathComponent(".uuremote_aeawu12345")
        let otherPlaceholder = client.appendingPathComponent(".uuremote_aeawu67890")
        let outside = root.appendingPathComponent(placeholder.lastPathComponent)
        let ordinary = server.appendingPathComponent("ordinary.txt")
        let nonempty = client.appendingPathComponent(".uuremote_aeawu111")
        let symlink = client.appendingPathComponent(".uuremote_aeawu222")
        let similar = client.appendingPathComponent(".uuremote_aeawu222.png")
        let transfer = server.appendingPathComponent(".uuremote_aeawv123")
        for path in [placeholder, otherPlaceholder, outside, ordinary, similar, transfer] {
            try Data().write(to: path)
        }
        try Data([1]).write(to: nonempty)
        try files.createSymbolicLink(at: symlink, withDestinationURL: ordinary)

        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
                                      bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false,
                                      isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        let png = bitmap.representation(using: .png, properties: [:])!
        let tiff = bitmap.representation(using: .tiff, properties: [:])!
        let jpeg = bitmap.representation(using: .jpeg, properties: [:])!

        func item(_ file: URL? = nil, image: Data? = nil,
                  type: NSPasteboard.PasteboardType = .png) -> NSPasteboardItem {
            let result = NSPasteboardItem()
            if let file { precondition(result.setString(file.absoluteString, forType: .fileURL)) }
            if let image { precondition(result.setData(image, forType: type)) }
            return result
        }

        func copy(_ items: [NSPasteboardItem]) {
            board.clearContents()
            precondition(board.writeObjects(items))
        }

        func expectUnchanged(_ items: [NSPasteboardItem], line: UInt = #line) {
            copy(items)
            let previous = board.changeCount
            fix.poll()
            precondition(board.changeCount == previous, "Unexpected rewrite at test line \(line)")
        }

        func expectImage(_ data: Data, _ type: NSPasteboard.PasteboardType, line: UInt = #line) {
            fix.poll()
            precondition(board.data(forType: type) == data, "Image data changed at test line \(line)")
            precondition(board.availableType(from: [.fileURL]) == nil, "Placeholder left at test line \(line)")
            precondition(NSImage(pasteboard: board) != nil, "Unreadable image at test line \(line)")
            let previous = board.changeCount
            fix.poll()
            precondition(board.changeCount == previous, "Reprocessed own write at test line \(line)")
        }

        copy([item(placeholder, image: png)])
        expectImage(png, .png)
        copy([item(otherPlaceholder), item(image: tiff, type: .tiff)])
        expectImage(tiff, .tiff)
        copy([item(placeholder, image: jpeg, type: .init("public.jpeg"))])
        expectImage(jpeg, .init("public.jpeg"))
        copy([item(placeholder)])
        fix.poll()
        precondition(board.setData(tiff, forType: .tiff))
        expectImage(tiff, .tiff)
        let invalid = item(placeholder, image: Data([1, 2, 3]))
        expectUnchanged([invalid])
        let protected = item(placeholder, image: png)
        precondition(protected.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")))
        expectUnchanged([protected])
        func textItem() -> NSPasteboardItem {
            let text = item()
            precondition(text.setString("test", forType: .string))
            return text
        }
        expectUnchanged([textItem()])
        expectUnchanged([item(placeholder, image: png), textItem()])
        expectUnchanged([item(image: png)])
        expectUnchanged([item(placeholder)])
        expectUnchanged([item(placeholder, image: png), item(ordinary)])
        expectUnchanged([item(placeholder, image: png), item(otherPlaceholder, image: tiff, type: .tiff)])
        expectUnchanged([item(placeholder, image: png), item(otherPlaceholder)])
        for file in [outside, ordinary, nonempty, symlink, similar, transfer] {
            expectUnchanged([item(file, image: png)])
        }

        // Exercise the file representations on both the controlling and controlled Mac.
        let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes + [
            "com.apple.pasteboard.promised-file-url", "public.url-name", "com.example.transfer-metadata"
        ]
        for url in [placeholder, otherPlaceholder] {
            let folder = url.deletingLastPathComponent().appendingPathComponent("Original files")
            try files.createDirectory(at: folder, withIntermediateDirectories: false)
            expectUnchanged([item(folder)])
            expectUnchanged([item(url, image: png), item(folder)])
            for (name, data) in [("原图.png", png), ("Photo 2.jpg", jpeg), ("notes.txt", Data("notes".utf8))] {
                let original = folder.appendingPathComponent(name)
                try data.write(to: original)
                expectUnchanged([item(original)])
                expectUnchanged([item(url, image: png), item(original)])
                let fileURL = board.pasteboardItems?.last?.string(forType: .fileURL)
                precondition(fileURL == original.absoluteString)
                precondition(try! Data(contentsOf: original) == data)
                let named = item(url, image: png)
                precondition(named.setString(name, forType: .string))
                expectUnchanged([named])
            }
            for name in promiseTypes {
                let promised = item(url, image: png)
                let type = NSPasteboard.PasteboardType(name)
                precondition(promised.setString("Photo.png", forType: type))
                expectUnchanged([promised])
                precondition(board.pasteboardItems?.first?.string(forType: type) == "Photo.png")
            }
        }

        board.clearContents()
        precondition(board.setPropertyList([otherPlaceholder.path], forType: .init("NSFilenamesPboardType")))
        precondition(board.setData(jpeg, forType: .init("public.jpeg")))
        expectImage(jpeg, .init("public.jpeg"))
        for _ in 0..<2 {
            copy([item(placeholder, image: png)])
            expectImage(png, .png)
        }
        expectUnchanged([item(placeholder, image: png)])
        precondition(try! Data(contentsOf: placeholder).isEmpty)

        // A new placeholder should trigger repair before the one-second idle check.
        copy([textItem()])
        fix.startMonitoring()
        let fresh = server.appendingPathComponent(".uuremote_aeawu345")
        try Data().write(to: fresh)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        copy([item(fresh, image: tiff, type: .tiff)])
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        precondition(board.availableType(from: [.fileURL]) == nil)
        precondition(board.data(forType: .tiff) == tiff)
        print("PASS: image formats, both UU directories, files, folders, promises, echo limits, notifications")
    }
}
