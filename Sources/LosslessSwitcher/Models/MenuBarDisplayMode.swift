enum MenuBarDisplayMode: String, CaseIterable, Identifiable {
    case icon
    case sampleRate

    var id: Self {
        self
    }

    var label: String {
        switch self {
        case .icon:
            "图标"
        case .sampleRate:
            "当前采样率"
        }
    }
}
