import AppKit
import PoorRichardSystem
import SwiftUI

/// Installs the app and its root daemon from a downloaded copy. `make install` uses the same script.
///
/// The app runs as an installer if it does not run from the installation folder.
struct Installer: Sendable {
    enum Failure: Error, Equatable { case cancelled, failed(String) }

    /// The app that contains the script and the daemon.
    let source: URL
    /// The folder of the installed app.
    let folder: URL
    /// Arguments for the script.
    var arguments: [String] = []

    static var current: Installer {
        #if DEBUG
        if CommandLine.arguments.contains("--installer") {
            return Installer(source: Bundle.main.bundleURL, folder: URL(filePath: Installation.folder + "Test"), arguments: ["--test"])
        }
        #endif
        return Installer(source: Bundle.main.bundleURL, folder: URL(filePath: Installation.folder))
    }

    /// A DEBUG build is an installer only with `--installer`.
    static var isWanted: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--installer") || CommandLine.arguments.contains(runArgument)
        #else
        Bundle.main.bundleURL.resolvingSymlinksInPath().path != Installation.folder + "/Poor Richard.app"
        #endif
    }

    /// A child process with this argument asks for the password, so the window of the installer does not freeze.
    static let runArgument = "--run-as-administrator"

    var installedVersion: String? {
        Bundle(url: folder.appending(path: "Poor Richard.app")).map(AppVersion.of)
    }

    /// Starts the script as root. macOS asks for the administrator password.
    func run() async throws(Failure) {
        // Root cannot read some folders of the user, for example Downloads. So the user makes a copy first.
        let copy = FileManager.default.temporaryDirectory.appending(path: "PoorRichard-\(UUID())")
        defer { try? FileManager.default.removeItem(at: copy) }
        let app = copy.appending(path: "Poor Richard.app"), requirement: String
        do {
            try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: app)
            requirement = try CodeHash.requirement(for: source)
        } catch { throw .failed(error.localizedDescription) }
        let command = Self.command(app: app.path, requirement: requirement, user: getuid(), arguments: arguments)
        let (status, output) = await Self.launch(source.appending(path: "Contents/MacOS/PoorRichard"), [Self.runArgument, command])
        switch status {
        case 0: return
        case 2: throw .cancelled
        default: throw .failed(output)
        }
    }

    /// Another program of the user could change the first copy. So root makes its own copy, checks its signature, and runs only that one.
    static func command(app: String, requirement: String, user: uid_t, arguments: [String]) -> String {
        """
        set -e; T=$(/usr/bin/mktemp -d /private/var/root/PoorRichard.XXXXXX); trap '/bin/rm -rf "$T"' EXIT; A="$T/Poor Richard.app"; \
        /usr/bin/ditto \(quoted(app)) "$A"; \
        /usr/bin/codesign --verify --strict -R=\(quoted(requirement)) "$A"; \
        /bin/bash "$A/Contents/Resources/Install/install.sh" \(user) \(arguments.map(quoted).joined(separator: " ")) 2>&1
        """
    }

    private static func quoted(_ text: String) -> String { "'" + text.replacing("'", with: "'\\''") + "'" }

    private static func launch(_ program: URL, _ arguments: [String]) async -> (Int32, String) {
        await withCheckedContinuation { result in
            let process = Process(), pipe = Pipe()
            process.executableURL = program
            process.arguments = arguments
            process.standardOutput = pipe
            process.terminationHandler = { process in
                let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                result.resume(returning: (process.terminationStatus, text.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            do { try process.run() } catch {
                process.terminationHandler = nil
                result.resume(returning: (1, error.localizedDescription))
            }
        }
    }

    /// The child process: runs the command as root and ends. Exit code 2: the user cancelled.
    @MainActor static func runAsAdministrator(_ command: String) -> Never {
        let text = command.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"")
        let script = NSAppleScript(source: "do shell script \"\(text)\" with prompt \"Poor Richard installs its protection service.\" with administrator privileges")
        var error: NSDictionary?
        let output = script?.executeAndReturnError(&error).stringValue
        if let error {
            print(error[NSAppleScript.errorMessage] as? String ?? "Unknown error")
            exit(error[NSAppleScript.errorNumber] as? Int == -128 ? 2 : 1)
        }
        print(output ?? "")
        exit(0)
    }
}

/// The window of the installer.
@MainActor final class InstallerDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    static func main() {
        if let i = CommandLine.arguments.firstIndex(of: Installer.runArgument), i + 1 < CommandLine.arguments.count {
            NSApplication.shared.setActivationPolicy(.accessory) // The password dialog can come to the front.
            Installer.runAsAdministrator(CommandLine.arguments[i + 1])
        }
        let app = NSApplication.shared, delegate = InstallerDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let quit = NSMenuItem(), menu = NSMenu()
        quit.submenu = NSMenu(title: "Poor Richard")
        quit.submenu?.addItem(NSMenuItem(title: "Quit Poor Richard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.addItem(quit)
        NSApp.mainMenu = menu
        let window = NSWindow(contentViewController: NSHostingController(rootView: InstallerView(installer: .current)))
        window.title = "Install Poor Richard"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct InstallerView: View {
    enum Stage: Equatable { case ready, working, done, failed(String) }

    let installer: Installer
    /// The version that was on this Mac before.
    private let old: String?
    private let new: String
    @State private var stage: Stage

    init(installer: Installer, old: String?? = nil, stage: Stage = .ready) {
        self.installer = installer
        self.old = old ?? installer.installedVersion
        new = AppVersion.current
        _stage = State(initialValue: stage)
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
            Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if case .failed(let message) = stage {
                ScrollView { WarningLabel(message).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 80)
            }
            Spacer(minLength: 0)
            buttons.controlSize(.large)
        }
        .multilineTextAlignment(.center)
        .padding(28)
        .padding(.top, 8)
        .frame(width: 440, height: 380)
    }

    private var title: LocalizedStringKey {
        switch stage {
        case .ready: old == nil ? "Install Poor Richard" : old == new ? "Install Poor Richard again" : "Update Poor Richard"
        case .working: "Installing…"
        case .done: old == nil ? "Poor Richard is installed" : "Poor Richard is up to date"
        case .failed: "The installation failed"
        }
    }

    private var detail: LocalizedStringKey {
        switch stage {
        case .ready:
            old == nil
                ? "The app installs a background service that locks the Mac in the evening, so macOS asks for an administrator password. Nothing locks until you finish the setup guide."
                : "Version \(old ?? "?") is on this Mac. This is version \(new). Your history and your settings stay."
        case .working: "This takes a few seconds."
        case .done:
            old == nil
                ? "Look for the moon in the menu bar. You can delete the downloaded app."
                : "Look at Settings \u{203A} Protection. macOS can remove the Accessibility permission after an update. You can delete the downloaded app."
        case .failed: "You can try again. Your history and your settings stay."
        }
    }

    @ViewBuilder private var buttons: some View {
        switch stage {
        case .working: ProgressView().controlSize(.small).frame(height: 28)
        case .done: Button("Done") { NSApp.terminate(nil) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        case .ready, .failed:
            HStack {
                Button("Cancel") { NSApp.terminate(nil) }.keyboardShortcut(.cancelAction)
                Button(stage == .ready ? (old == nil || old == new ? "Install" : "Update") : "Try Again", action: install)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func install() {
        stage = .working
        Task {
            do throws(Installer.Failure) {
                try await installer.run()
                stage = .done
            } catch {
                switch error {
                case .cancelled: stage = .ready
                case .failed(let message): stage = .failed(message.isEmpty ? "Unknown error" : message)
                }
            }
        }
    }
}
