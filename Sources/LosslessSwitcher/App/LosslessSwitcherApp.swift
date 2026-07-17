import AppKit
import SwiftUI

@main
struct LosslessSwitcherApp: App {
    private let minimumMainContentWidth: CGFloat = 820
    private let idealMainContentWidth: CGFloat = 1000
    private let maximumMainContentWidth: CGFloat = 1100
    private let regularMainContentHeight: CGFloat = 492
    private let compactMainContentHeight: CGFloat = 548
    private let mainLayoutBreakpoint: CGFloat = 1000

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = SwitcherStore(
        audioService: CoreAudioDeviceService(),
        musicService: MusicNowPlayingService()
    )

    var body: some Scene {
        Window("无损切换器", id: "main") {
            ContentView(store: store)
                .frame(
                    minWidth: minimumMainContentWidth,
                    idealWidth: idealMainContentWidth,
                    maxWidth: maximumMainContentWidth,
                    minHeight: regularMainContentHeight,
                    idealHeight: regularMainContentHeight,
                    maxHeight: compactMainContentHeight
                )
                .background {
                    WindowSizeLimiter(
                        minimumContentWidth: minimumMainContentWidth,
                        maximumContentWidth: maximumMainContentWidth,
                        layoutBreakpoint: mainLayoutBreakpoint,
                        regularContentHeight: regularMainContentHeight,
                        compactContentHeight: compactMainContentHeight
                    )
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: idealMainContentWidth, height: regularMainContentHeight)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("刷新") {
                    store.refresh()
                }
                .keyboardShortcut("r", modifiers: [.command])
            }
        }

        MenuBarExtra {
            MenuBarContentView(store: store)
        } label: {
            MenuBarLabelView(store: store)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(store: store)
        }
        .windowResizability(.contentSize)
    }
}

private struct MenuBarLabelView: View {
    @ObservedObject var store: SwitcherStore
    @Environment(\.openWindow) private var openWindow
    @State private var didRequestStartupWindow = false

    var body: some View {
        label
            .onAppear {
                requestStartupWindowIfNeeded()
            }
    }

    @ViewBuilder
    private var label: some View {
        switch store.menuBarDisplayMode {
        case .icon:
            Image(systemName: store.menuBarSymbolName)
                .font(.system(size: 26, weight: .bold))
                .frame(width: 30, height: 22)
                .scaleEffect(1.18)
        case .sampleRate:
            Text(store.menuBarSampleRate)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
    }

    private func requestStartupWindowIfNeeded() {
        guard !didRequestStartupWindow else {
            return
        }

        didRequestStartupWindow = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !MainWindowPresenter.activateExistingMainWindow() else {
                return
            }
            openWindow(id: "main")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = image
        }

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        guard !flag else {
            return true
        }

        return !MainWindowPresenter.activateExistingMainWindow()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        false
    }
}
