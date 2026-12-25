// The page's files, from `www/` in the app, answered at `<scheme>://localhost/`.
//
// SPDX-License-Identifier: MIT
import Foundation
import WebKit

final class Files: NSObject, WKURLSchemeHandler {
    private let root = Bundle.main.bundleURL.appendingPathComponent("www", isDirectory: true).standardizedFileURL
    private let policy: String

    init(policy: String) {
        self.policy = policy
    }

    // Read and answered in one go, on the main thread: a stopped task must not be answered, and
    // none can be stopped in the middle of this.
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
        var path = url.path
        while path.hasPrefix("/") { path.removeFirst() }
        if path.isEmpty { path = "index.html" }
        let file = root.appendingPathComponent(path).standardizedFileURL
        let inside = url.host == "localhost" && file.path.hasPrefix(root.path + "/")
        guard inside, let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            return answer(task, url, status: 404, type: "text/plain; charset=utf-8", data: Data())
        }
        let ext = file.pathExtension.lowercased()
        answer(task, url, status: 200, type: Self.types[ext] ?? "application/octet-stream", data: data, html: ext == "html")
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private func answer(_ task: WKURLSchemeTask, _ url: URL, status: Int, type: String, data: Data, html: Bool = false) {
        var headers = [
            "Content-Type": type,
            "Content-Length": String(data.count),
            "X-Content-Type-Options": "nosniff",
            "Cache-Control": "no-cache",
        ]
        if html, !policy.isEmpty { headers["Content-Security-Policy"] = policy }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else {
            return task.didFailWithError(URLError(.badServerResponse))
        }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    private static let types = [
        "html": "text/html; charset=utf-8",
        "js": "text/javascript; charset=utf-8",
        "mjs": "text/javascript; charset=utf-8",
        "css": "text/css; charset=utf-8",
        "json": "application/json; charset=utf-8",
        "txt": "text/plain; charset=utf-8",
        "svg": "image/svg+xml; charset=utf-8",
        "wasm": "application/wasm",
        "png": "image/png",
        "jpg": "image/jpeg",
        "webp": "image/webp",
        "woff2": "font/woff2",
        "woff": "font/woff",
        "ttf": "font/ttf",
        "otf": "font/otf",
        "mp4": "video/mp4",
    ]
}
