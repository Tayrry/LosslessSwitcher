import AppKit
import SwiftUI

struct MenuBarContentView: View {
    private let compactMenuTextWidth: CGFloat = 150

    @ObservedObject var store: SwitcherStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Toggle("自动切换", isOn: $store.automaticSwitchingEnabled)

        Picker("状态栏显示", selection: $store.menuBarDisplayMode) {
            ForEach(MenuBarDisplayMode.allCases) { mode in
                Text(mode.label).tag(mode)
            }
        }

        Divider()

        Section("当前输出") {
            VStack(alignment: .leading, spacing: 3) {
                Text(outputDeviceName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(outputSampleRate)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: compactMenuTextWidth, alignment: .leading)
        }

        Divider()

        Button("打开无损切换器") {
            showMainWindow()
        }

        Button("退出") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private var outputDeviceName: String {
        guard let device = store.visibleDefaultDevice else {
            return "没有输出设备"
        }

        return device.name
    }

    private var outputSampleRate: String {
        guard let device = store.visibleDefaultDevice else {
            return "未提供"
        }

        return SampleRateFormatter.string(device.currentSampleRate)
    }

    private func showMainWindow() {
        if MainWindowPresenter.activateExistingMainWindow() {
            return
        }

        openWindow(id: "main")
        DispatchQueue.main.async {
            MainWindowPresenter.activateExistingMainWindow()
        }
    }
}
