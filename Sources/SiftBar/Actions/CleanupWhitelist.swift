import Foundation

/// Paths SiftBar is allowed to move to the Trash.
///
/// Collectors only produce these paths today, but the executor checks again so
/// a collector bug (or a forged item) can never delete data outside the known
/// cache locations. The check also rejects path traversal and symlink escapes.
enum CleanupWhitelist {
    static func roots(home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [String] {
        [
            "\(home)/.npm/_cacache",
            "\(home)/.expo",
            "\(home)/Library/Developer/Xcode/DerivedData",
            "\(home)/Library/Developer/Xcode/iOS DeviceSupport",
            "\(home)/.gradle/caches",
            "\(home)/Library/Caches/Homebrew",
            "\(home)/Library/Developer/CoreSimulator/Caches",
            "\(home)/Library/Caches",
            "\(home)/Library/pnpm/store",
            "\(home)/.bun/install/cache",
            "\(home)/.cache/uv",
            "\(home)/.cargo/registry/cache",
            "\(home)/go/pkg/mod/cache",
            "/Library/Developer/CoreSimulator/Caches"
        ]
    }

    static func allows(_ path: String, home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> Bool {
        allows(path, roots: roots(home: home))
    }

    /// Leftovers are user data under Application Support, never caches. They
    /// get a separate, narrower check: exactly one top-level, non-Apple,
    /// non-hidden folder directly inside Application Support.
    static func allowsLeftover(
        _ path: String,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> Bool {
        guard path.hasPrefix("/") else { return false }

        let supportRoot = URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path

        let candidate = URL(fileURLWithPath: path)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path

        guard candidate.hasPrefix(supportRoot + "/") else { return false }

        let relative = String(candidate.dropFirst(supportRoot.count + 1))
        guard !relative.isEmpty,
              !relative.contains("/"),
              !relative.hasPrefix("."),
              !relative.hasPrefix("com.apple.") else {
            return false
        }

        return true
    }

    /// App uninstaller components get strict parent-directory and naming checks
    /// per component kind. Only immediate children of the known user/app roots
    /// are allowed, never `/System/*`, `com.apple.*`, hidden entries, traversal,
    /// or SiftBar's own bundle.
    static func allowsUninstallComponent(
        _ path: String,
        kind: UninstallComponentKind,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        currentBundlePath: String = Bundle.main.bundlePath
    ) -> Bool {
        guard path.hasPrefix("/"),
              !path.split(separator: "/").contains("..") else {
            return false
        }

        let candidate = URL(fileURLWithPath: path)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path

        guard candidate != "/System", !candidate.hasPrefix("/System/") else {
            return false
        }

        if !currentBundlePath.isEmpty {
            let resolvedBundle = URL(fileURLWithPath: currentBundlePath)
                .standardizedFileURL
                .resolvingSymlinksInPath()
                .path
            if candidate == resolvedBundle || candidate.hasPrefix(resolvedBundle + "/") {
                return false
            }
        }

        let allowedParents = uninstallParentDirectories(for: kind, home: home)
        var matchedRelative: String?

        for parent in allowedParents {
            let resolvedParent = URL(fileURLWithPath: parent)
                .standardizedFileURL
                .resolvingSymlinksInPath()
                .path
            if candidate.hasPrefix(resolvedParent + "/") {
                matchedRelative = String(candidate.dropFirst(resolvedParent.count + 1))
                break
            }
        }

        guard let relative = matchedRelative,
              !relative.isEmpty,
              !relative.contains("/"),
              !relative.hasPrefix("."),
              !relative.lowercased().hasPrefix("com.apple.") else {
            return false
        }

        switch kind {
        case .appBundle:
            return relative.hasSuffix(".app")
        case .appSupport:
            return !OrphanCollector.isSystemOwned(relative)
        case .cache, .logs, .webkit, .httpStorages:
            return true
        case .preferences, .launchAgent:
            return relative.hasSuffix(".plist")
        case .savedState:
            return relative.hasSuffix(".savedState")
        case .container:
            return !SensitivePaths.mediaNames.contains(relative.lowercased())
        }
    }

    private static func uninstallParentDirectories(
        for kind: UninstallComponentKind,
        home: String
    ) -> [String] {
        switch kind {
        case .appBundle:
            return ["/Applications", "\(home)/Applications"]
        case .appSupport:
            return ["\(home)/Library/Application Support"]
        case .cache:
            return ["\(home)/Library/Caches"]
        case .preferences:
            return ["\(home)/Library/Preferences"]
        case .savedState:
            return ["\(home)/Library/Saved Application State"]
        case .logs:
            return ["\(home)/Library/Logs"]
        case .webkit:
            return ["\(home)/Library/WebKit"]
        case .httpStorages:
            return ["\(home)/Library/HTTPStorages"]
        case .container:
            return ["\(home)/Library/Containers"]
        case .launchAgent:
            return ["\(home)/Library/LaunchAgents"]
        }
    }

    /// Roots are passed explicitly so tests can use a temporary directory.
    static func allows(_ path: String, roots: [String]) -> Bool {
        guard path.hasPrefix("/") else { return false }

        let candidate = URL(fileURLWithPath: path)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path

        return roots.contains { root in
            let resolvedRoot = URL(fileURLWithPath: root)
                .standardizedFileURL
                .resolvingSymlinksInPath()
                .path

            return candidate == resolvedRoot || candidate.hasPrefix(resolvedRoot + "/")
        }
    }

    /// Final gate run right before moving to the Trash. It re-checks the
    /// whitelist and refuses symlinks: `attributesOfItem` reports the link
    /// itself (lstat semantics), it does not follow it. `trashItem` would move
    /// a swapped symlink instead of its target, but refusing is clearer and
    /// turns a silent surprise into an explicit failure.
    static func isSafeToTrash(
        _ path: String,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> Bool {
        guard allows(path, home: home) else { return false }
        return isNotSymbolicLink(path)
    }

    static func isSafeLeftoverToTrash(
        _ path: String,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> Bool {
        guard allowsLeftover(path, home: home) else { return false }
        return isNotSymbolicLink(path)
    }

    static func isSafeUninstallComponentToTrash(
        _ path: String,
        kind: UninstallComponentKind,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        currentBundlePath: String = Bundle.main.bundlePath
    ) -> Bool {
        guard allowsUninstallComponent(
            path,
            kind: kind,
            home: home,
            currentBundlePath: currentBundlePath
        ) else {
            return false
        }
        return isNotSymbolicLink(path)
    }

    private static func isNotSymbolicLink(_ path: String) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let type = attributes[.type] as? FileAttributeType else {
            return false
        }
        return type != .typeSymbolicLink
    }
}

/// Errors raised by the final cleanup checks. The message is shown to the user.
enum CleanupError: LocalizedError {
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .refused(let message):
            return message
        }
    }
}
