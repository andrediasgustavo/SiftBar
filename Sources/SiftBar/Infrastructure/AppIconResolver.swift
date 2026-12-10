import AppKit
import Foundation

/// Cached lookup for real macOS application icons shown alongside running
/// processes, app bundles, and related rows. Returns `nil` when no `.app`
/// bundle exists on disk so UI rows can fall back cleanly to SF Symbols.
@MainActor
final class AppIconResolver {
    static let shared = AppIconResolver()

    private let cache = NSCache<NSString, NSImage>()

    private init() {}

    func icon(for item: ScanItem) -> NSImage? {
        if let bundlePath = item.appBundlePath,
           let image = icon(forPath: bundlePath) {
            return image
        }

        if item.category == .processes && !item.isProtected {
            let candidates = [
                "/Applications/\(item.title).app",
                "\(NSHomeDirectory())/Applications/\(item.title).app"
            ]
            for path in candidates {
                if let image = icon(forPath: path) {
                    return image
                }
            }
        }

        return nil
    }

    func icon(forPath path: String) -> NSImage? {
        guard !path.isEmpty else { return nil }

        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        guard FileManager.default.fileExists(atPath: path) else {
            return nil
        }

        let image = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(image, forKey: key)
        return image
    }
}
