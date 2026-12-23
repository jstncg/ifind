import AppKit
import MachO
import Security

/// macOS lets iFind read every text on this Mac, and every program that it takes for iFind. So iFind runs only as it was built, takes nothing from whoever starts it,
/// and lends its permission to nobody.
enum Seal {
    /// The first thing that iFind does, before it opens a file.
    static func check() {
        _ = ChatDB.env // a test build keeps what it was told
        // CFFIXED_USER_HOME would move its home, and a setting such as UNZIPOPT would reach the programs that it starts.
        for name in ProcessInfo.processInfo.environment.keys { unsetenv(name) }
        #if !IFIND_TESTS
        UserDefaults.standard.setVolatileDomain([:], forName: UserDefaults.argumentDomain) // "-recent x" would count as saved
        #endif
        guard !whole else { return }
        if replaced { openAgain(quiet: CommandLine.arguments.contains("--quiet")); exit(0) }
        let why = "This copy of iFind was changed after it was built, so please install iFind again."
        FileHandle.standardError.write(Data((why + "\n").utf8))
        if E2E.script == nil, !CommandLine.arguments.contains("--quiet") {
            NSApplication.shared.setActivationPolicy(.accessory)
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = why
            alert.runModal()
        }
        exit(1)
    }

    /// The app on the disk is the one that was signed, with its helpers and its model: 50 ms for all of it. An ad-hoc signature counts as well.
    private static var whole: Bool {
        var me: SecCode?, mine: SecStaticCode?, disk: SecStaticCode?, about: CFDictionary?
        func hash(_ code: SecStaticCode) -> Data? { SecCodeCopySigningInformation(code, [], &about); return (about as? [String: Any])?[kSecCodeInfoUnique as String] as? Data }
        // What lies at the place of iFind is what runs. Another whole app could have taken that place after the start, and macOS follows the first one to wherever it was moved.
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCheckValidity(me, SecCSFlags(rawValue: noNetwork), nil) == errSecSuccess, SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &disk) == errSecSuccess, let disk, let runs = hash(mine), runs == hash(disk),
              SecStaticCodeCheckValidity(disk, SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSCheckAllArchitectures | noNetwork), nil) == errSecSuccess else { return false }
        SecCodeCopySigningInformation(disk, SecCSFlags(rawValue: kSecCSInternalInformation), &about)
        let list = ((about as? [String: Any])?["ResourceDirectory"] as? [String: Any])?["files2"] as? [String: [String: Any]]
        if let hash = list?["Helpers/sender"]?["cdhash"] as? Data { SecRequirementCreateWithString("cdhash H\"\(hash.map { String(format: "%02x", $0) }.joined())\"" as CFString, [], &sender) }
        return true
    }
    /// Somebody quit iFind and opened it again, and just then a new version took its place (Updates.swift): another whole iFind of the same team lies here now. Then that one starts, and nobody reads that iFind was changed.
    /// The one that runs cannot be asked for its certificate any more, only for its rights: they name the team.
    private static var replaced: Bool {
        guard let me = SecTaskCreateFromSelf(nil), let group = (SecTaskCopyValueForEntitlement(me, "com.apple.security.application-groups" as CFString, nil) as? [String])?.first else { return false }
        var disk: SecStaticCode?, rule: SecRequirement?
        SecRequirementCreateWithString("anchor apple generic and identifier \"\(group.dropFirst(11))\" and certificate leaf[subject.OU] = \"\(group.prefix(10))\"" as CFString, [], &rule)
        guard let rule, SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &disk) == errSecSuccess, let disk else { return false }
        return SecStaticCodeCheckValidity(disk, SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSCheckAllArchitectures | noNetwork), rule) == errSecSuccess
    }
    /// Opens the iFind that lies at this place as soon as this one has ended. ifNobodyDoes: only when none came from here in the ten seconds after that, and not at all when this one goes on for a minute (Updates.now).
    static func openAgain(quiet: Bool = false, ifNobodyDoes: Bool = false) {
        var words = [Bundle.main.bundlePath] + (quiet ? ["--args", "--quiet"] : [])
        #if IFIND_TESTS
        words = ChatDB.env.filter { $0.key.hasPrefix("IFIND_") }.flatMap { ["--env", "\($0.key)=\($0.value)"] } + words
        #endif
        Seal.leave("/bin/sh", ["-c", (ifNobodyDoes ? "i=0; while /bin/kill -0 $0 2>/dev/null; do [ $((i+=1)) -lt 600 ] || exit; /bin/sleep 0.1; done; for i in 1 2 3 4 5 6 7 8 9 10; do /bin/sleep 1; /bin/ps -xwwo comm= | /usr/bin/grep -Fxq \"$1\" && exit; done" : "while /bin/kill -0 $0 2>/dev/null; do /bin/sleep 0.05; done") + "; shift; for i in 1 2 3 4 5 6 7 8; do /usr/bin/open \"$@\" && exit; /bin/sleep 0.3; done", "\(getpid())", Bundle.main.executablePath ?? ""] + words)
    }
    /// Does the one who quits iFind now want it back? Only while the steps of the welcome are open (AppDelegate.applicationShouldTerminate).
    static var quitToReopen: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == AEEventID(kAEQuitApplication), !Updates.going else { return false } // the installer of a new version quits iFind in the same way, and opens the new one itself
        let sender = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value ?? 0
        return (event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) == nil || isSettings(sender))
            && NSRunningApplication(processIdentifier: sender)?.bundleIdentifier != Bundle.main.bundleIdentifier // another iFind that takes its place is no "Quit & Reopen"
    }
    /// System Settings gives the same reason as the end of a session (kAEReallyLogOut, macOS 27.2.1): only the one who asks tells them apart.
    private static func isSettings(_ pid: pid_t) -> Bool {
        var path = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &path, 4096) > 0 && String(cString: path).hasPrefix("/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/")
    }
    private static let noNetwork: UInt32 = 1 << 29 // kSecCSNoNetworkAccess, which has no name in Swift
    /// How macOS knows the program that sends (sender.swift): by the hash of its code, as it stands in the signature of iFind.
    private static var sender: SecRequirement?

    /// Where iFind keeps what it read. macOS asks the user before another program may look into a folder in here, or move it. With a certificate the folder belongs to the team
    /// that signed iFind: build.sh writes its name into the app. Without one, iFind gets there through its Full Disk Access.
    static let folder = shut ?? ChatDB.home.appendingPathComponent("Library/Group Containers/\(Bundle.main.bundleIdentifier ?? "co.ryulabs.ifind")")
    /// The folder of the team. nil without a certificate.
    static let shut: URL? = {
        guard let me = SecTaskCreateFromSelf(nil), let group = (SecTaskCopyValueForEntitlement(me, "com.apple.security.application-groups" as CFString, nil) as? [String])?.first,
              let shut = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group), access(shut.path, W_OK) == 0 else { return nil }
        return shut
    }()

    /// Marks a copy that iFind made, with its size and its time, and makes it read-only: then Preview asks for a place of its own when somebody signs it.
    static func mark(_ copy: String) {
        let file = Darwin.open(copy, O_RDONLY | O_NOFOLLOW)
        defer { Darwin.close(file) }
        fchmod(file, 0o600)
        let now = looks(file)
        fsetxattr(file, name, now, now.utf8.count, 0, 0)
        fchmod(file, 0o400)
    }
    private static let name = "co.ryulabs.ifind.copy"
    private static func looks(_ file: Int32) -> String {
        var about = stat()
        return fstat(file, &about) == 0 ? "\(about.st_size) \(about.st_mtimespec.tv_sec).\(about.st_mtimespec.tv_nsec)" : ""
    }

    /// Deletes the copies in a folder, and the folder when it is empty then. Never anything else: a copy that somebody changed all the same is somebody's work.
    /// Where other programs can write, one could put a link to the folder of Messages in the way while iFind deletes, and iFind would delete chat.db for it. So each step starts from the
    /// folder that is open, and none follows a link.
    static func clear(_ path: String, in parent: Int32 = AT_FDCWD) {
        let here = openat(parent, path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard here >= 0 else { return }
        defer { Darwin.close(here) }
        var about = stat()
        guard fstat(here, &about) == 0 else { return }
        if about.st_mode & S_IFMT == S_IFDIR {
            for one in names(here) { clear(one, in: here) }
            unlinkat(parent, path, AT_REMOVEDIR)
        } else {
            var then = [UInt8](repeating: 0, count: 100)
            let long = fgetxattr(here, name, &then, then.count, 0, 0)
            if long > 0, String(decoding: then[..<long], as: UTF8.self) == looks(here) { unlinkat(parent, path, 0) }
        }
    }
    /// Deletes a folder with all that lies in it, for the half copies of iFind in Applications (Home.swift). The same steps as above: of a link only the link itself goes, never what it leads to.
    static func remove(_ path: String, in parent: Int32 = AT_FDCWD) {
        if unlinkat(parent, path, 0) == 0 { return } // a file or a link: macOS refuses this for a folder
        let here = openat(parent, path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard here >= 0 else { return }
        defer { Darwin.close(here) }
        for one in names(here) { remove(one, in: here) }
        unlinkat(parent, path, AT_REMOVEDIR)
    }
    /// What lies in an open folder.
    private static func names(_ folder: Int32) -> [String] {
        guard let list = fdopendir(dup(folder)) else { return [] }
        defer { closedir(list) }
        var inside: [String] = []
        while let entry = readdir(list) { inside.append(withUnsafeBytes(of: &entry.pointee.d_name) { String(decoding: $0.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self) }) }
        return inside.filter { $0 != "." && $0 != ".." }
    }

    /// A file of the page. It is a part of the program (build.sh), and macOS kills a program with one changed byte. A file beside it could be changed after the check.
    static func page(_ path: String) -> Data? {
        var size: UInt = 0
        guard path.contains("/"), path.utf8.count <= 16, let bytes = getsectiondata(#dsohandle.assumingMemoryBound(to: mach_header_64.self), "__TEXT", path, &size) else { return nil }
        return Data(bytes: bytes, count: Int(size))
    }

    /// iFind starts other programs only here. A child may read what its parent may, so each is told to stand on its own: it can read no text, whoever wrote it, and whatever a file from
    /// a stranger does to it. It gets two open files of iFind, what it reads and where it prints, and no other.
    private static func start(_ program: String, _ words: [String], input: Int32, output: Int32) -> pid_t? {
        typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
        guard input >= 0, let disclaim = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim").map({ unsafeBitCast($0, to: Disclaim.self) }) else { return nil }
        var how: posix_spawnattr_t?, files: posix_spawn_file_actions_t?, pid: pid_t = 0
        posix_spawnattr_init(&how); posix_spawn_file_actions_init(&files)
        defer { posix_spawnattr_destroy(&how); posix_spawn_file_actions_destroy(&files) }
        posix_spawnattr_setflags(&how, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) // it gets no other open file of iFind
        posix_spawn_file_actions_adddup2(&files, input, 0)
        posix_spawn_file_actions_adddup2(&files, output, 1)
        posix_spawn_file_actions_addopen(&files, 2, "/dev/null", O_WRONLY, 0)
        var words = ([program] + words).map { strdup($0) } + [nil], variables: [UnsafeMutablePointer<CChar>?] = [nil] // it gets none
        #if IFIND_TESTS
        variables = ChatDB.env.filter { $0.key.hasPrefix("IFIND_ASK_") }.map { strdup("\($0.key)=\($0.value)") } + [nil] // where the made-up company is
        #endif
        defer { (words + variables).forEach { free($0) } }
        guard disclaim(&how, 1) == 0, posix_spawn(&pid, program, &files, &how, &words, &variables) == 0 else { return nil }
        return pid
    }

    /// What a program prints. A file from a stranger comes to it open, as its input.
    static func ask(_ program: String, _ words: [String] = [], about file: String = "/dev/null") -> Data? {
        let input = Darwin.open(file, O_RDONLY | O_CLOEXEC), pipe = Pipe()
        defer { Darwin.close(input) }
        guard let pid = start(program, words, input: input, output: pipe.fileHandleForWriting.fileDescriptor) else { return nil }
        try? pipe.fileHandleForWriting.close()
        let said = try? pipe.fileHandleForReading.read(upToCount: 20_000_000) // shortcut: at most 20 MB, a packed bomb stops there
        kill(pid, SIGKILL)
        waitpid(pid, nil, 0)
        return said
    }

    /// A program that goes on after iFind: it opens iFind again (AppDelegate.openAfterwards).
    static func leave(_ program: String, _ words: [String]) {
        let nothing = Darwin.open("/dev/null", O_RDWR | O_CLOEXEC)
        _ = start(program, words, input: nothing, output: nothing)
        Darwin.close(nothing)
    }

    /// A program that iFind talks to. `heard` gets what it prints, and nil when it is over. When iFind ends, in whatever way, its input closes, and that ends it too.
    /// quiet: a program that says nothing for so many seconds hangs, and is killed.
    static func keep(_ program: String, _ words: [String], quiet: Double, heard: @escaping (Data?) -> Void) -> Child? {
        let to = Pipe(), from = Pipe()
        guard let pid = start(program, words, input: to.fileHandleForReading.fileDescriptor, output: from.fileHandleForWriting.fileDescriptor) else { return nil }
        try? to.fileHandleForReading.close(); try? from.fileHandleForWriting.close()
        _ = fcntl(to.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) // writing to one that is gone is an error, and not the end of iFind
        let child = Child(pid, to.fileHandleForWriting, quiet)
        from.fileHandleForReading.readabilityHandler = { [from] end in
            _ = from // nobody else holds it, and without it this end closes: then the program dies at its first word
            var said = Data(count: 65_536)
            let size = said.withUnsafeMutableBytes { Darwin.read(end.fileDescriptor, $0.baseAddress, $0.count) } // availableData would end iFind when this fails
            guard size <= 0 else { child.alive(); return heard(said.prefix(size)) }
            end.readabilityHandler = nil
            child.bury()
            heard(nil)
        }
        return child
    }

    final class Child {
        private let pid: pid_t, input: FileHandle, quiet: Double, lock = NSLock(), line = DispatchQueue(label: "co.ryulabs.ifind.child")
        private var over = false, ending = false, clock: DispatchWorkItem?, closed = false // closed: only for `line`
        fileprivate init(_ pid: pid_t, _ input: FileHandle, _ quiet: Double) { (self.pid, self.input, self.quiet) = (pid, input, quiet); alive() }

        /// Writes to it. That waits until the program reads, so it has a line of its own, and closing the input stands in the same one.
        func feed(_ write: @escaping (FileHandle) throws -> Void) { line.async { if !self.closed { try? write(self.input) } } }

        /// Closes its input, and that ends it. One that is still there after `grace` seconds is killed.
        func end(grace: Double) { line.async { self.closed = true; try? self.input.close() }; limit(grace, last: true) }

        fileprivate func alive() { limit(quiet) }
        /// From now on it may say nothing for as long as it wants.
        func rest() { lock.withLock { clock?.cancel() } }
        private func limit(_ seconds: Double, last: Bool = false) {
            lock.withLock {
                guard !over, !ending else { return }
                ending = last
                clock?.cancel()
                let new = DispatchWorkItem { [weak self] in self?.bury() }
                clock = new
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: new)
            }
        }

        /// Once: macOS gives the number of a program that was buried to another one.
        fileprivate func bury() {
            guard lock.withLock({ defer { over = true; clock?.cancel() }; return !over }) else { return }
            kill(pid, SIGKILL)
            waitpid(pid, nil, 0)
        }

        /// The very program that was signed with iFind runs there. Its file could be another one since `check`, so macOS says it about the running one, and only then a key goes in. At first
        /// sandbox-exec runs there, which becomes the sender some 10 ms later. macOS can look at a new program for seconds, on a busy Mac: so this waits up to 10.
        var isSender: Bool {
            guard let rule = Seal.sender else { return false }
            var apple: SecRequirement?, code: SecCode?, others = 0
            SecRequirementCreateWithString("anchor apple" as CFString, [], &apple)
            func runs(_ rule: SecRequirement?) -> Bool {
                SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess && code.map { SecCodeCheckValidity($0, SecCSFlags(rawValue: Seal.noNetwork), rule) == errSecSuccess } == true
            }
            for _ in 0..<2000 where others < 40 && lock.withLock({ !over }) {
                if runs(rule) { return true }
                if !runs(apple) { others += 1 } // neither: in the moment of the change, or for good
                usleep(5000)
            }
            return false
        }
    }
}
