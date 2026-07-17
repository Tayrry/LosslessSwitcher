import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: SwitcherStore

    private var accentColor: Color {
        Color(nsColor: store.themeColor)
    }

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 18) {
                SettingsSection(title: "自动切换") {
                    VStack(spacing: 0) {
                        SettingsToggleRow(
                            title: "自动匹配采样率",
                            description: "切歌后按当前曲目重新设置默认输出",
                            isOn: $store.automaticSwitchingEnabled
                        )

                        Divider()
                            .padding(.leading, 14)

                        SettingsToggleRow(
                            title: "仅在播放时切换",
                            description: "暂停或停止时保留当前输出格式",
                            isOn: $store.switchOnlyWhilePlaying
                        )
                        .disabled(!store.automaticSwitchingEnabled)
                    }
                }

                SettingsSection(title: "状态栏") {
                    HStack(spacing: 20) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("显示内容")
                                .font(.body.weight(.medium))

                            Text("选择常驻菜单栏的信息")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 12)

                        Picker("显示内容", selection: $store.menuBarDisplayMode) {
                            ForEach(MenuBarDisplayMode.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 210)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 64)
                }
            }
            .padding(20)
        }
        .tint(accentColor)
        .animation(.easeInOut(duration: 0.18), value: store.usesLightGlass)
        .animation(.easeOut(duration: 0.14), value: store.automaticSwitchingEnabled)
        .animation(.easeOut(duration: 0.14), value: store.menuBarDisplayMode)
        .frame(width: 470, height: 300)
        .preferredColorScheme(.dark)
    }
}

private struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .padding(.leading, 4)

            content
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                }
        }
    }
}

private struct SettingsToggleRow: View {
    let title: String
    let description: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.medium))

                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(.horizontal, 14)
        .frame(height: 64)
    }
}
