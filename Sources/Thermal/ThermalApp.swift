import AppKit
import CThermal
import SwiftUI

@main
struct ThermalApp: App {
    @State private var store = Store()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let updaterController = UpdaterController()

    init() {
        // Before anything reads a snapshot: the C header and the Rust core
        // describe the same structs twice, and a drift between them is silent.
        SnapshotBridge.verifyABI()
        // Establishes the CPU baseline so the first tick shows real rates
        // instead of zeroes.
        thermal_init()
    }

    var body: some Scene {
        Window("Thermal", id: WindowID.main) {
            MainWindow()
                .environment(store)
                .task { store.start() }
                .onAppear { store.windowOpen = true }
                .onDisappear { store.windowOpen = false }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: NSApplication.didBecomeActiveNotification)
                ) { _ in store.appActive = true }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: NSApplication.didResignActiveNotification)
                ) { _ in store.appActive = false }
        }
        .defaultSize(width: 980, height: 620)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                CheckForUpdatesCommand(updater: updaterController.updater)
            }
        }

        MenuBarExtra {
            MenuBarPanel()
                .environment(store)
                // The popover's lifecycle is how we know the menu is open, and
                // therefore that a 1s refresh is worth paying for.
                .onAppear {
                    store.start()
                    store.menuOpen = true
                }
                .onDisappear { store.menuOpen = false }
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

enum WindowID {
    static let main = "thermal-main"
}

/// The menu bar title. Rendered as plain text — redrawing an `NSImage` every
/// second would cost more than the sampling does.
///
/// It reads `store.menuBarText` and nothing else on purpose: observing the
/// snapshot would invalidate this view on every sweep, including the ones whose
/// rounded figures are identical to the last.
private struct MenuBarLabel: View {
    let store: Store

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "gauge.with.dots.needle.33percent")
            Text(store.menuBarText)
                .monospacedDigit()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Closing the window leaves Thermal running in the menu bar, which is
        // the point of the menu bar presence.
        false
    }
}
