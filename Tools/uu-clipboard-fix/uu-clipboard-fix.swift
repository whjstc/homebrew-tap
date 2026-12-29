import AppKit
import ImageIO
import OSLog
import UniformTypeIdentifiers

private let log = Logger(subsystem: "uu-clipboard-fix", category: "clipboard")

@MainActor
final class ClipboardFix {
    private let board: NSPasteboard
    private let directories: Set<String>
    private let imageTypes: [NSPasteboard.PasteboardType] = [.png, .tiff, .init("public.jpeg")]
    private let filenamesType = UTType(tag: "NSFilenamesPboardType",
                                       tagClass: .init(rawValue: "com.apple.nspboard-type"),
                                       conformingTo: .data).map { NSPasteboard.PasteboardType($0.identifier) }
    private var lastChange = -1
    private var retryUntil: TimeInterval = 0
    private lazy var timer = DispatchSource.makeTimerSource(queue: .main)
    private var watchers: [String: DispatchSourceFileSystemObject] = [:]
    private var nextWatchCheck: TimeInterval = 0
    private var fastUntil: TimeInterval = 0
    private var repairs: [(time: TimeInterval, hash: Int)] = []

    init(board: NSPasteboard, applicationSupport: URL) {
        self.board = board
        directories = Set(["com.netease.uuremote", "com.netease.uuremote.server"].map {
            applicationSupport.appendingPathComponent($0 + "/Clipboard").standardizedFileURL.path
        })
    }

    func startMonitoring() {
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.activate()
        tick()
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextWatchCheck {
            // Either UU component may create its clipboard directory after login.
            for path in directories where watchers[path] == nil {
                watchDirectory(path)
            }
            nextWatchCheck = now + 30
        }
        autoreleasepool { poll() }
        let interval = now < fastUntil ? 100 : 1000
        timer.schedule(deadline: .now() + .milliseconds(interval), leeway: .milliseconds(interval / 10))
    }

    private func watchDirectory(_ path: String) {
        let descriptor = open(path, O_EVTONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else {
            let code = errno
            if code != ENOENT {
                log.error("Cannot watch UU clipboard directory (errno \(code))")
            }
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .revoke], queue: .main
        )
        source.setCancelHandler { close(descriptor) }
        source.setEventHandler { [weak self] in
            guard let self, let watcher = watchers[path] else { return }
            if !watcher.data.isDisjoint(with: [.rename, .delete, .revoke]) {
                watchers.removeValue(forKey: path)?.cancel()
                nextWatchCheck = 0
            }
            // UU can create a file before it publishes the URL or the image.
            fastUntil = ProcessInfo.processInfo.systemUptime + 3
            retryUntil = fastUntil
            tick()
        }
        watchers[path] = source
        source.activate()
    }

    private func isPlaceholder(_ item: NSPasteboardItem) -> Bool {
        guard let value = item.string(forType: .fileURL),
              let url = URL(string: value), url.isFileURL,
              url.host == nil || url.host == "" || url.host == "localhost",
              directories.contains(url.deletingLastPathComponent().standardizedFileURL.path),
              url.lastPathComponent.range(of: #"^\.uuremote_aeawu[0-9]+\z"#, options: .regularExpression) != nil
        else { return false }

        // Accept a legacy filename list only if it names this exact placeholder.
        if let filenamesType, item.types.contains(filenamesType) {
            guard let paths = item.propertyList(forType: filenamesType) as? [String],
                  paths == [url.path] else { return false }
        }
        if item.types.contains(.URL), item.string(forType: .URL) != value { return false }
        if item.types.contains(.string) {
            guard let text = item.string(forType: .string), text == value || text == url.path else { return false }
        }

        do {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            return info.isRegularFile == true && info.isSymbolicLink == false && info.fileSize == 0
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return false // UU may remove the placeholder on the next copy.
        } catch {
            log.error("Cannot inspect UU placeholder (error \((error as NSError).code))")
            return false
        }
    }

    // UU can put the URL and pixels on one item, or provide a separate image item.
    private func imageItem() -> NSPasteboardItem? {
        guard let items = board.pasteboardItems, items.count <= 2 else { return nil }
        var image: NSPasteboardItem?
        var foundPlaceholder = false
        for item in items {
            // Inspect actual item types. The board also advertises synthesized aliases.
            // Leave file promises, transfer metadata and any unknown representations intact.
            let hasFile = item.types.contains(.fileURL)
            for type in item.types where !imageTypes.contains(type) {
                guard hasFile, type == .fileURL || type == .URL || type == .string || type == filenamesType
                else { return nil }
            }
            let hasImage = item.availableType(from: imageTypes) != nil
            if hasFile {
                guard !foundPlaceholder, isPlaceholder(item) else { return nil }
                foundPlaceholder = true
            } else if !hasImage {
                return nil
            }
            if hasImage {
                guard image == nil else { return nil }
                image = item
            }
        }
        return foundPlaceholder ? image : nil
    }

    private func validatedImage(_ item: NSPasteboardItem) -> (NSPasteboard.PasteboardType, Data)? {
        for type in imageTypes where item.types.contains(type) {
            guard let data = item.data(forType: type),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetType(source) as String? == type.rawValue,
                  CGImageSourceCreateImageAtIndex(source, 0, nil) != nil,
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { continue }
            return (type, data)
        }
        return nil
    }

    func poll() {
        let change = board.changeCount
        let now = ProcessInfo.processInfo.systemUptime
        if change != lastChange {
            lastChange = change
            retryUntil = now + 3
        } else if now >= retryUntil {
            return
        }

        // A delayed pasteboard provider may publish its image after the file URL.
        guard let types = board.types, !types.isEmpty else { return }
        guard types.contains(.fileURL) else {
            retryUntil = fastUntil
            return
        }
        guard imageTypes.contains(where: types.contains) else { return }
        guard let item = imageItem() else {
            retryUntil = 0
            return
        }
        guard let (type, data) = validatedImage(item) else { return }
        retryUntil = 0

        // Bound repeated echoes without caching the screenshot or restoring any older copy.
        var hasher = Hasher()
        data.withUnsafeBytes { hasher.combine(bytes: $0) }
        let hash = hasher.finalize()
        repairs.removeAll { now - $0.time > 8 }
        guard repairs.count < 8, repairs.filter({ $0.hash == hash }).count < 3 else {
            log.notice("UU rewrite limit reached")
            return
        }
        // Stage the image before clearing the board. A newer copy always takes priority.
        let replacement = NSPasteboardItem()
        guard replacement.setData(data, forType: type), board.changeCount == change else { return }
        let owned = board.prepareForNewContents(with: .currentHostOnly)
        guard board.changeCount == owned else { return }
        if !board.writeObjects([replacement]) {
            guard board.changeCount == owned else { return }
            guard board.setData(data, forType: type) else {
                log.error("Failed to write image to pasteboard")
                return
            }
        }
        repairs.append((now, hash))
        log.notice("Removed UU placeholder and restored inline image")
    }
}

#if !TESTING
@main
struct UUClipboardFix {
    static func main() throws {
        guard CommandLine.arguments.count == 1 else {
            print("Usage: uu-clipboard-fix")
            exit(CommandLine.arguments.dropFirst().elementsEqual(["--help"]) ? 0 : 64)
        }
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        )
        let fix = ClipboardFix(board: .general, applicationSupport: support)
        #if compiler(>=6.1)
        if #available(macOS 15.4, *) {
            let access = NSPasteboard.general.accessBehavior
            if access == .alwaysDeny {
                log.error("Clipboard access denied. Allow uu-clipboard-fix in System Settings.")
            } else {
                log.notice("Pasteboard access behavior: \(access.rawValue, privacy: .public)")
            }
        }
        #endif
        fix.startMonitoring()
        log.notice("Monitoring the pasteboard for UU image placeholders")
        withExtendedLifetime(fix) { RunLoop.main.run() }
    }
}
#endif
