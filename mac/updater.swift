import Foundation
import Sparkle

/// Brings a new version of iFind. iFind itself has no network code, and Sparkle never comes into it: so this is a program of its own, and iFind starts it once a day in the same way as the one that sends (Seal.start). macOS lets it read
/// no text. It takes no argument and knows one app, the one that it stands in.
///
/// The address and our public key stand in the signed Info.plist of that app (build.sh), and the address counts only from there: every program can write into the settings of iFind. A version counts only when it is newer, and when
/// the whole file is signed by us: with our key or, for the day when that key is lost, with our Developer ID. Sparkle looks at that before it opens the file. Of the app in it, it sees only that its signature is whole, and not whose it is.
/// Who is asked learns nothing about who asks: no cookie, no version, no language of the Mac. Only its address on the internet, as with every page.
///
/// It says "ready 0.7" when that version waits for the next quit of iFind. On a line "now" it puts it in at once, and iFind starts anew. It ends with its input, and then the installer of Sparkle goes on waiting for the quit.
final class Quiet: NSObject, SPUUpdaterDelegate, SPUUserDriver {
    let app: Bundle
    var install: (() -> Void)?
    init(_ app: Bundle) { self.app = app }

    func feedURLString(for updater: SPUUpdater) -> String? { app.infoDictionary?["SUFeedURL"] as? String ?? "" }
    func allowedSystemProfileKeys(for updater: SPUUpdater) -> [String]? { [] } // or a program that writes two settings could make it tell what Mac this is
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock now: @escaping () -> Void) -> Bool { ready(item, now); return true }
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor check: SPUUpdateCheck, error: (any Error)?) { // there is nothing new, or it did not work: the next day is soon enough. iFind does not hear why (Seal.start), only somebody who starts this by hand
        FileHandle.standardError.write(Data("\(error.map { "\(($0 as NSError).code) \($0.localizedDescription) \(($0 as NSError).userInfo[NSUnderlyingErrorKey] ?? "")" } ?? "done")\n".utf8))
        exit(0)
    }
    private func ready(_ item: SUAppcastItem, _ now: @escaping () -> Void) {
        install = now
        FileHandle.standardOutput.write(Data("ready \(item.displayVersionString)\n".utf8))
    }

    // What Sparkle would show. One that waits already since the day before counts as ready, and all that needs a yes of somebody is left alone.
    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) { if state.stage == .installing { ready(item) { reply(.install) } } else { reply(.dismiss) } }
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) { reply(.dismiss) }
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) { reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false)) }
    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateReleaseNotes(with data: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}
    func dismissUpdateInstallation() {}
}

HTTPCookieStorage.shared.cookieAcceptPolicy = .never // GitHub gives every guest a number for a year, and Sparkle would keep it
URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0)
let place = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() // iFind.app/Contents/Helpers/updater
guard CommandLine.arguments.count == 1, let app = Bundle(url: place), app.bundleIdentifier != nil else { exit(2) }
let quiet = Quiet(app), updater = SPUUpdater(hostBundle: app, applicationBundle: app, userDriver: quiet, delegate: quiet)
updater.userAgentString = "iFind"
updater.httpHeaders = ["Accept-Language": "en"]
do { try updater.start() } catch { exit(1) }
updater.checkForUpdatesInBackground()
Thread.detachNewThread { // not with readLine: while that waits it holds a lock which the XML parser of macOS wants too, and then the feed is never read
    var said: [UInt8] = [], piece = [UInt8](repeating: 0, count: 64)
    while case let n = read(0, &piece, piece.count), n > 0 {
        said += piece[..<n]
        while let end = said.firstIndex(of: 10) { if said[..<end].elementsEqual("now".utf8) { DispatchQueue.main.async { quiet.install?() } }; said.removeSubrange(...end) }
    }
    exit(0) // iFind closed this end, or is gone
}
RunLoop.main.run()
