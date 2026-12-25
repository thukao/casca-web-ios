// What the page asks of the phone:
//
//   const r = await window.webkit.messageHandlers.shell.postMessage({ method, args })
//
//   begin(name, mime, bytes)   opens a file; gives its id, or "" when it doesn't fit
//   write(id, base64)          adds a piece; false when it couldn't be written
//   finish(id, share)          "saved" (in Photos), "shared", "cancelled", "denied" or "failed";
//                              what Photos doesn't take goes to the share sheet too
//   cancel(id)                 gives up on the file
//   awake(on, work)            keeps the screen on; with a text, asks for some time in the background
//   haptic(strong)             a tap
//   settings()                 the app's page in Settings (permissions)
//   theme(dark)                the colour behind the page
//
// Only the app's own page, in the main frame, is answered.
//
// SPDX-License-Identifier: MIT
import Photos
import UIKit
import WebKit

final class Bridge: NSObject, WKScriptMessageHandlerWithReply {
    typealias Reply = (Any?, String?) -> Void

    private struct Writing {
        let url: URL
        let mime: String
        let handle: FileHandle
    }

    private weak var screen: Screen?
    private let config: Config
    /// One at a time, in the order they came: the pieces of a file must not swap places.
    private let queue = DispatchQueue(label: "shell.files", qos: .userInitiated)
    private var open: [String: Writing] = [:]
    private var background: UIBackgroundTaskIdentifier = .invalid

    init(screen: Screen, config: Config) {
        self.screen = screen
        self.config = config
        super.init()
        queue.async { try? FileManager.default.removeItem(at: Self.folder) }
    }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping Reply) {
        let reply: Reply = { value, error in DispatchQueue.main.async { replyHandler(value, error) } }
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == config.scheme, origin.host == "localhost" else {
            return reply(nil, "origin not allowed")
        }
        guard let body = message.body as? [String: Any], let method = body["method"] as? String else {
            return reply(nil, "bad message")
        }
        let args = body["args"] as? [Any] ?? []
        let text = { (i: Int) -> String in args.count > i ? (args[i] as? String ?? "") : "" }
        let flag = { (i: Int) -> Bool in args.count > i ? (args[i] as? Bool ?? false) : false }
        switch method {
        case "begin":
            let bytes = args.count > 2 ? ((args[2] as? NSNumber)?.int64Value ?? 0) : 0
            queue.async { reply(self.begin(name: text(0), mime: text(1), bytes: bytes), nil) }
        case "write":
            queue.async { reply(self.write(id: text(0), base64: text(1)), nil) }
        case "finish":
            queue.async { self.finish(id: text(0), share: flag(1), reply) }
        case "cancel":
            queue.async {
                self.cancel(id: text(0))
                reply(nil, nil)
            }
        case "awake":
            awake(flag(0), work: text(1))
            reply(nil, nil)
        case "haptic":
            UIImpactFeedbackGenerator(style: flag(0) ? .medium : .light).impactOccurred()
            reply(nil, nil)
        case "settings":
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            reply(nil, nil)
        case "theme":
            screen?.paint(dark: flag(0))
            reply(nil, nil)
        case "report" where config.report:
            queue.async {
                let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                try? Data(text(0).utf8).write(to: documents.appendingPathComponent("report.json"), options: .atomic)
                reply(nil, nil)
            }
        default:
            reply(nil, "unknown method: \(method)")
        }
    }

    // MARK: - files

    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("outgoing", isDirectory: true)

    private func begin(name: String, mime: String, bytes: Int64) -> String {
        let id = UUID().uuidString
        let dir = Self.folder.appendingPathComponent(id, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let free = try dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
            // Zero is also what a system that can't tell says.
            if let free, free > 0, free < bytes + 50_000_000 { throw CocoaError(.fileWriteOutOfSpace) }
            let url = dir.appendingPathComponent(Self.clean(name))
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let type = mime.split(separator: ";").first.map(String.init) ?? ""
            open[id] = Writing(url: url, mime: type.lowercased(), handle: try FileHandle(forWritingTo: url))
            return id
        } catch {
            try? FileManager.default.removeItem(at: dir)
            return ""
        }
    }

    private static func clean(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let safe = name.components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespaces)
        return safe.isEmpty || safe.hasPrefix(".") ? "file" + safe : String(safe.suffix(120))
    }

    private func write(id: String, base64: String) -> Bool {
        guard let file = open[id], let data = Data(base64Encoded: base64) else { return false }
        do {
            try file.handle.write(contentsOf: data)
            return true
        } catch {
            return false
        }
    }

    private func finish(id: String, share: Bool, _ reply: @escaping Reply) {
        guard let file = open.removeValue(forKey: id) else { return reply("failed", nil) }
        do { try file.handle.close() } catch {
            remove(file.url)
            return reply("failed", nil)
        }
        let done: (String) -> Void = { outcome in
            self.queue.async { self.remove(file.url) }
            reply(outcome, nil)
        }
        if share { return self.share(file.url, done) }
        guard let kind = Gallery.kind(of: file.url, mime: file.mime) else { return self.share(file.url, done) }
        Gallery.save(file.url, as: kind, done)
    }

    private func cancel(id: String) {
        guard let file = open.removeValue(forKey: id) else { return }
        try? file.handle.close()
        remove(file.url)
    }

    /// What was being written when the page went away.
    func cancelAll() {
        queue.async { for id in Array(self.open.keys) { self.cancel(id: id) } }
        awake(false, work: "")
    }

    private func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    private func share(_ url: URL, _ done: @escaping (String) -> Void) {
        DispatchQueue.main.async {
            guard let screen = self.screen else { return done("failed") }
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            sheet.completionWithItemsHandler = { _, completed, _, error in
                done(completed ? "shared" : error == nil ? "cancelled" : "failed")
            }
            sheet.popoverPresentationController?.sourceView = screen.view
            sheet.popoverPresentationController?.sourceRect = CGRect(x: screen.view.bounds.midX, y: screen.view.bounds.maxY - 40, width: 1, height: 1)
            screen.top.present(sheet, animated: true)
        }
    }

    // MARK: - the phone

    private func awake(_ on: Bool, work: String) {
        UIApplication.shared.isIdleTimerDisabled = on
        if background != .invalid {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        guard on, !work.isEmpty else { return }
        // Some seconds more if the person looks at another app in the middle of the work.
        background = UIApplication.shared.beginBackgroundTask(withName: "work") { [weak self] in
            guard let self, self.background != .invalid else { return }
            UIApplication.shared.endBackgroundTask(self.background)
            self.background = .invalid
        }
    }
}

/// Photos, asking only to add. Apart from the bridge: its callbacks come on a queue of their own.
enum Gallery {
    static func kind(of url: URL, mime: String) -> PHAssetResourceType? {
        switch url.pathExtension.lowercased() {
        case "mp4", "mov", "m4v": return mime.hasPrefix("video/") ? .video : nil
        case "jpg", "jpeg", "png", "gif", "heic": return mime.hasPrefix("image/") ? .photo : nil
        default: return nil
        }
    }

    static func save(_ url: URL, as kind: PHAssetResourceType, _ done: @escaping (String) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { return done("denied") }
            PHPhotoLibrary.shared().performChanges({
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = url.lastPathComponent
                PHAssetCreationRequest.forAsset().addResource(with: kind, fileURL: url, options: options)
            }, completionHandler: { ok, _ in done(ok ? "saved" : "failed") })
        }
    }
}
