// Prototype app. Each subcommand is one Phase 0 test.
import AppKit
import ProbeShared

setvbuf(stdout, nil, _IONBF, 0)
let args = CommandLine.arguments
func arg(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
func seconds(_ fallback: Double) -> Double { Double(arg("--seconds") ?? "") ?? fallback }
func flag(_ name: String) -> Bool { args.contains(name) }
if let p = arg("--log") { ProbeLog.shared.path = p }

/// Runs on its own thread, so it ends the process also if the main thread hangs.
func deadMan(_ s: Double) {
    Thread.detachNewThread { Thread.sleep(forTimeInterval: s); log("dead-man timer: exit"); _exit(0) }
}

MainActor.assumeIsolated {
    switch args.dropFirst().first ?? "menubar" {
    case "menubar": runMenuBar()
    case "overlay": runOverlay()
    case "gamma": gammaTest()
    case "grayscale": grayscaleTest()
    case "refresh": refreshTest()
    case "volume": volumeTest()
    case "launchwatch": launchWatchTest()
    case "scroll": scrollTest()
    case "displaysleep": displaySleepTest()
    case "xpc": xpcTest()
    case "fetch": fetchTest()
    case "wallpaper": wallpaperTest()
    default: print("unknown subcommand"); exit(2)
    }
}
