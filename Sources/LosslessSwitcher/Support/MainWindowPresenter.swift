import AppKit

enum MainWindowPresenter {
    private static let mainWindowTitle = "无损切换器"
    static let mainWindowIdentifier = NSUserInterfaceItemIdentifier("LosslessSwitcherMainWindow")

    @MainActor
    @discardableResult
    static func activateExistingMainWindow() -> Bool {
        NSApp.activate(ignoringOtherApps: true)

        guard let window = NSApp.windows.first(where: isMainWindow) else {
            return false
        }

        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        return true
    }

    @MainActor
    private static func isMainWindow(_ window: NSWindow) -> Bool {
        window.identifier == mainWindowIdentifier || window.title == mainWindowTitle
    }
}
