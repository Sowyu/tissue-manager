import AppKit
import Observation

/// Finds new versions among the GitHub releases and installs them. An update has to be signed with the same certificate
/// as the app that is running, so nothing else can take its place, whatever the download turns out to be.
@MainActor @Observable
final class Updater {
    struct Release: Equatable {
        let version: String
        let page: URL
        let image: URL
    }

    enum State: Equatable { case idle, checking, upToDate, available(Release), installing(Release), failed(String) }

    private(set) var state = State.idle { didSet { onChange() } }
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private let schedule = NSBackgroundActivityScheduler(identifier: "org.anikodev.TissueManager.updates")

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    static let releases = URL(string: "https://github.com/Sowyu/tissue-manager/releases")!
    /// Can be pointed elsewhere to try an update before it is published. The signature still has to match.
    private static var feed: URL {
        UserDefaults.standard.string(forKey: "updateFeed").flatMap(URL.init(string:)) ?? URL(string: "https://api.github.com/repos/Sowyu/tissue-manager/releases/latest")!
    }

    /// Looks once a day, whenever macOS finds a good moment.
    func setAutomatic(_ on: Bool) {
        schedule.invalidate()
        guard on else { return }
        schedule.repeats = true
        schedule.interval = 24 * 60 * 60
        schedule.schedule { [weak self] finished in
            Task { @MainActor in
                await self?.check()
                finished(.finished)
            }
        }
    }

    func check() async {
        if case .installing = state { return }
        state = .checking
        do {
            let found = try await Updater.latest()
            state = Updater.isNewer(found.version, than: Updater.version) ? .available(found) : .upToDate
        } catch {
            state = .failed("Couldn't get the list of versions from GitHub.")
        }
    }

    func install(_ release: Release) async {
        guard let requirement = Signature.own else {
            // Built from source and signed for this Mac only, so there is nothing to check a download against.
            NSWorkspace.shared.open(release.page)
            return
        }
        state = .installing(release)
        do {
            let current = Bundle.main.bundleURL
            try await Task.detached { try await Updater.replace(current, with: release, trusting: requirement) }.value
            relaunch()
        } catch {
            state = .failed((error as? Problem)?.text ?? "Couldn't install the update. \(error.localizedDescription)")
        }
    }

    // MARK: The work

    struct Problem: Error { let text: String }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

    nonisolated static func parse(_ data: Data) -> Release? {
        struct Reply: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: URL }
            let tag_name: String
            let html_url: URL
            let assets: [Asset]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), let image = reply.assets.first(where: { $0.name.hasSuffix(".dmg") }) else { return nil }
        return Release(version: String(reply.tag_name.drop { $0 == "v" }), page: reply.html_url, image: image.browser_download_url)
    }

    private static func latest() async throws -> Release {
        var request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("TissueManager", forHTTPHeaderField: "User-Agent")
        guard let release = parse(try await URLSession.shared.data(for: request).0) else { throw Problem(text: "") }
        return release
    }

    private nonisolated static func replace(_ current: URL, with release: Release, trusting requirement: SecRequirement) async throws {
        let files = FileManager.default
        let (image, _) = try await URLSession.shared.download(from: release.image)
        // On the same disk as the app, so the swap at the end is a single step.
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true)
        defer { try? files.removeItem(at: work) }
        let disk = work.appending(path: "image.dmg"), mount = work.appending(path: "mount"), fresh = work.appending(path: "Tissue Manager.app")
        try files.moveItem(at: image, to: disk)
        try files.createDirectory(at: mount, withIntermediateDirectories: true)
        guard try runTool("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-mountpoint", mount.path, disk.path]) == 0 else {
            throw Problem(text: "The download was damaged. Try again.")
        }
        defer { _ = try? runTool("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
        try files.copyItem(at: mount.appending(path: "Tissue Manager.app"), to: fresh)
        // Checked after copying: this is the very copy that gets installed.
        guard Signature.isValid(fresh, for: requirement) else { throw Problem(text: "The update isn't signed by the same developer, so it wasn't installed.") }
        let version = NSDictionary(contentsOf: fresh.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String ?? "0"
        guard isNewer(version, than: await Updater.version) else { throw Problem(text: "The download isn't newer than what you have.") }
        _ = try files.replaceItemAt(current, withItemAt: fresh)
    }
}

/// Code signatures, checked with the certificate this app itself carries.
enum Signature {
    /// What an app has to satisfy to be from the same developer. nil for builds without a certificate.
    static var own: SecRequirement? {
        var code: SecCode?, still: SecStaticCode?, requirement: SecRequirement?, text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
              SecCodeCopyDesignatedRequirement(still, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, (text as String?)?.contains("certificate") == true else { return nil }
        return requirement
    }

    static func isValid(_ app: URL, for requirement: SecRequirement) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let everything = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, everything, requirement) == errSecSuccess
    }
}
