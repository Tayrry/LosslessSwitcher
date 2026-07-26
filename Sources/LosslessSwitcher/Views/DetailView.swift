import AppKit
import SwiftUI

private let neutralControlTint = Color(white: 0.28)
private let standardControlHeight: CGFloat = 44
private let standardControlWidth: CGFloat = 60
private let contentEdgeInset: CGFloat = 28
private let contentTopPadding: CGFloat = 14
private let contentPanelSpacing: CGFloat = 12
private let nowPlayingPanelPadding: CGFloat = 24
private let ratesPanelHorizontalPadding = nowPlayingPanelPadding
private let ratesPanelVerticalPadding: CGFloat = 20
private let artworkSummarySpacing: CGFloat = 24
private let regularArtworkSize: CGFloat = 210
private let compactArtworkSize = regularArtworkSize
private let nowPlayingContentHeight = regularArtworkSize
private let nowPlayingPanelHeight = nowPlayingContentHeight + nowPlayingPanelPadding * 2
private let contentChangeAnimation = Animation.easeInOut(duration: 0.22)
private let outputLayoutAnimation = Animation.easeInOut(duration: 0.26)
private let outputSummaryLayoutAnimation = Animation.timingCurve(
    0.22,
    0.72,
    0.22,
    1.00,
    duration: 0.38
)
private let panelDividerLayoutAnimation = Animation.easeInOut(duration: 0.14)
private let panelDividerAppearanceDelay = Duration.milliseconds(180)
private let automaticSwitchLeftwardLayoutAnimation = Animation.timingCurve(
    0.20,
    0.80,
    0.20,
    1.00,
    duration: 0.21
)
private let automaticSwitchRightwardLayoutAnimation = Animation.timingCurve(
    0.18,
    0.72,
    0.20,
    1.00,
    duration: 0.30
)
private let controlStateAnimation = Animation.easeOut(duration: 0.14)
private let sectionTitleFont = Font.system(size: 16, weight: .semibold)
private let fieldLabelFont = Font.system(size: 12, weight: .semibold)
private let fieldValueFont = Font.system(size: 15, weight: .semibold)
private let outputRateFont = Font.system(size: 34, weight: .semibold)
private let metadataFont = Font.system(size: 12, weight: .medium)
private let sampleRateButtonFontSize: CGFloat = 13
private let trackArtistFont = Font.system(size: 15, weight: .medium)
private let trackAlbumFont = Font.system(size: 13, weight: .regular)
private let trackTitleFontSize: CGFloat = 23

private struct LightGlassKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var usesLightGlass: Bool {
        get { self[LightGlassKey.self] }
        set { self[LightGlassKey.self] = newValue }
    }
}

private let primaryContentText = Color.white.opacity(0.98)
private let secondaryContentText = Color.white.opacity(0.82)
private let tertiaryContentText = Color.white.opacity(0.66)
private let panelDividerColor = Color.white.opacity(0.2)

private func readableAccentColor(_ color: NSColor) -> Color {
    guard let rgbColor = color.usingColorSpace(.deviceRGB) else {
        return Color.white.opacity(0.78)
    }

    var hue: CGFloat = 0
    var saturation: CGFloat = 0
    var brightness: CGFloat = 0
    var alpha: CGFloat = 0
    rgbColor.getHue(
        &hue,
        saturation: &saturation,
        brightness: &brightness,
        alpha: &alpha
    )

    if saturation < 0.14 {
        return Color.white.opacity(0.82)
    }

    return Color(
        nsColor: NSColor(
            hue: hue,
            saturation: min(max(saturation, 0.42), 0.68),
            brightness: max(brightness, 0.84),
            alpha: 1
        )
    )
}

private struct OutputSummarySlideModifier: ViewModifier {
    let direction: CGFloat
    let animatesAppearance: Bool
    @State private var isVisible: Bool

    init(direction: CGFloat, animatesAppearance: Bool) {
        self.direction = direction
        self.animatesAppearance = animatesAppearance
        _isVisible = State(initialValue: !animatesAppearance)
    }

    func body(content: Content) -> some View {
        content
            .opacity(isVisible ? 1 : 0)
            .offset(x: isVisible ? 0 : direction * 24)
            .onAppear {
                guard animatesAppearance else {
                    isVisible = true
                    return
                }

                isVisible = false
                Task { @MainActor in
                    await Task.yield()
                    withAnimation(outputSummaryLayoutAnimation) {
                        isVisible = true
                    }
                }
            }
    }
}

private extension View {
    func outputSummarySlide(
        direction: CGFloat,
        animatesAppearance: Bool
    ) -> some View {
        modifier(
            OutputSummarySlideModifier(
                direction: direction,
                animatesAppearance: animatesAppearance
            )
        )
    }
}

private let automaticSwitchButtonCoordinateSpace = "automatic-switch-button"

private struct AutomaticSwitchButtonPlacement: Equatable {
    let frame: CGRect
    let usesCompactLayout: Bool
}

private struct AutomaticSwitchButtonPlacementKey: PreferenceKey {
    static var defaultValue: AutomaticSwitchButtonPlacement? { nil }

    static func reduce(
        value: inout AutomaticSwitchButtonPlacement?,
        nextValue: () -> AutomaticSwitchButtonPlacement?
    ) {
        value = nextValue() ?? value
    }
}

struct DetailView: View {
    @ObservedObject var store: SwitcherStore
    @Namespace private var outputSummaryNamespace
    @Namespace private var sampleRatesNamespace
    @State private var hasCompletedInitialPresentation = false
    @State private var automaticSwitchButtonPosition: CGPoint?
    @State private var automaticSwitchButtonUsesCompactLayout: Bool?

    var body: some View {
        GeometryReader { geometry in
            let usesCompactLayout = geometry.size.width < 1000
            let contentWidth = max(
                geometry.size.width - contentEdgeInset * 2,
                0
            )
            let availableContentHeight = max(
                geometry.size.height - contentTopPadding - contentEdgeInset,
                0
            )

            ZStack {
                ArtworkBackdrop(url: store.currentTrack.artworkFileURL)

                if usesCompactLayout {
                    content(
                        usesCompactLayout: true,
                        fillsAvailableRateHeight: false,
                        animatesOutputSummaryAppearance: hasCompletedInitialPresentation,
                        outputSummaryNamespace: outputSummaryNamespace,
                        sampleRatesNamespace: sampleRatesNamespace
                    )
                    .frame(
                        width: contentWidth,
                        height: availableContentHeight,
                        alignment: .topLeading
                    )
                    .padding(.top, contentTopPadding)
                    .padding(.bottom, contentEdgeInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else {
                    content(
                        usesCompactLayout: false,
                        fillsAvailableRateHeight: true,
                        animatesOutputSummaryAppearance: hasCompletedInitialPresentation,
                        outputSummaryNamespace: outputSummaryNamespace,
                        sampleRatesNamespace: sampleRatesNamespace
                    )
                    .frame(
                        width: contentWidth,
                        height: availableContentHeight,
                        alignment: .topLeading
                    )
                    .padding(.top, contentTopPadding)
                    .padding(.bottom, contentEdgeInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .coordinateSpace(name: automaticSwitchButtonCoordinateSpace)
            .onPreferenceChange(AutomaticSwitchButtonPlacementKey.self) { placement in
                guard let placement,
                      placement.frame.width > 0,
                      placement.frame.height > 0 else {
                    return
                }

                let targetPosition = CGPoint(
                    x: placement.frame.midX,
                    y: placement.frame.midY
                )

                if let previousLayout = automaticSwitchButtonUsesCompactLayout,
                   previousLayout != placement.usesCompactLayout {
                    automaticSwitchButtonUsesCompactLayout = placement.usesCompactLayout
                    let movesRight = targetPosition.x > (
                        automaticSwitchButtonPosition?.x ?? targetPosition.x
                    )
                    let animation = movesRight
                        ? automaticSwitchRightwardLayoutAnimation
                        : automaticSwitchLeftwardLayoutAnimation
                    withAnimation(animation) {
                        automaticSwitchButtonPosition = targetPosition
                    }
                } else {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        automaticSwitchButtonUsesCompactLayout = placement.usesCompactLayout
                        automaticSwitchButtonPosition = targetPosition
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                if let automaticSwitchButtonPosition {
                    AutomaticSwitchButton(
                        isEnabled: store.automaticSwitchingEnabled,
                        themeColor: Color(nsColor: store.themeColor)
                    ) {
                        store.automaticSwitchingEnabled.toggle()
                    }
                    .position(automaticSwitchButtonPosition)
                }
            }
            .foregroundStyle(primaryContentText)
            .environment(\.usesLightGlass, store.usesLightGlass)
            .animation(controlStateAnimation, value: store.automaticSwitchingEnabled)
        }
        .preferredColorScheme(.dark)
        .task {
            guard !hasCompletedInitialPresentation else {
                return
            }

            await Task.yield()
            hasCompletedInitialPresentation = true
        }
    }

    @ViewBuilder
    private func content(
        usesCompactLayout: Bool,
        fillsAvailableRateHeight: Bool,
        animatesOutputSummaryAppearance: Bool,
        outputSummaryNamespace: Namespace.ID,
        sampleRatesNamespace: Namespace.ID
    ) -> some View {
        VStack(alignment: .leading, spacing: contentPanelSpacing) {
            HeaderPanel(store: store)
            NowPlayingPanel(
                store: store,
                usesCompactLayout: usesCompactLayout,
                animatesOutputSummaryAppearance: animatesOutputSummaryAppearance,
                outputSummaryNamespace: outputSummaryNamespace
            )
            if usesCompactLayout {
                CompactOutputRatesPanel(
                    store: store,
                    animatesOutputSummaryAppearance: animatesOutputSummaryAppearance,
                    outputSummaryNamespace: outputSummaryNamespace,
                    sampleRatesNamespace: sampleRatesNamespace
                )
            } else {
                RatesPanel(
                    store: store,
                    fillsAvailableHeight: fillsAvailableRateHeight,
                    sampleRatesNamespace: sampleRatesNamespace
                )
            }
        }
        .animation(outputLayoutAnimation, value: usesCompactLayout)
    }
}

private struct ArtworkBackdrop: View {
    let url: URL?

    @State private var displayedImage: NSImage?
    @State private var displayedURL: URL?
    @State private var fallbackTask: Task<Void, Never>?

    private let renderedSize = CGSize(width: 1330, height: 840)
    private let transitionDuration = 0.26
    private let fallbackDelay: Duration = .milliseconds(360)

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color(nsColor: .windowBackgroundColor)

                if let displayedImage {
                    Image(nsImage: displayedImage)
                        .resizable()
                        .scaledToFill()
                        .id(displayedURL?.absoluteString ?? "artwork-backdrop")
                        .frame(
                            width: renderedSize.width,
                            height: renderedSize.height
                        )
                        .compositingGroup()
                        .blur(radius: 64)
                        .saturation(0.82)
                        .contrast(1.08)
                        .opacity(0.9)
                        .transition(.opacity)
                }

                Color.black.opacity(displayedImage == nil ? 0.14 : 0.46)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            updateDisplayedImage(animated: false)
        }
        .onChange(of: url) { _, _ in
            updateDisplayedImage(animated: true)
        }
        .onDisappear {
            fallbackTask?.cancel()
        }
    }

    private func updateDisplayedImage(animated: Bool) {
        fallbackTask?.cancel()

        if let image = ArtworkImageCache.image(at: url) {
            setDisplayedImage(image, sourceURL: url, animated: animated)
            return
        }

        fallbackTask = Task { @MainActor in
            do {
                try await Task.sleep(for: fallbackDelay)
                guard !Task.isCancelled else {
                    return
                }
                setDisplayedImage(nil, sourceURL: url, animated: animated)
            } catch {
                return
            }
        }
    }

    private func setDisplayedImage(_ image: NSImage?, sourceURL: URL?, animated: Bool) {
        let updates = {
            displayedImage = image
            displayedURL = image == nil ? nil : sourceURL
        }

        if animated {
            withAnimation(.easeInOut(duration: transitionDuration), updates)
        } else {
            updates()
        }
    }
}

private struct HeaderPanel: View {
    @ObservedObject var store: SwitcherStore

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .bottom, spacing: 9) {
                    Text("无损切换器")
                        .font(.system(size: 22, weight: .semibold))

                    Text(store.automaticSwitchingEnabled ? "已开启" : "已关闭")
                        .font(.caption2)
                        .fontWeight(.medium)
                        .foregroundStyle(
                            store.automaticSwitchingEnabled
                                ? readableAccentColor(store.themeColor)
                                : secondaryContentText
                        )
                }

                Text("Apple Music · 默认输出同步")
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryContentText)
            }
            .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 24)
        }
        .padding(.horizontal, 2)
    }
}

private struct NowPlayingPanel: View {
    @ObservedObject var store: SwitcherStore
    let usesCompactLayout: Bool
    let animatesOutputSummaryAppearance: Bool
    let outputSummaryNamespace: Namespace.ID

    private var track: MusicTrack {
        store.currentTrack
    }

    var body: some View {
        Group {
            if usesCompactLayout {
                HStack(alignment: .top, spacing: artworkSummarySpacing) {
                    AlbumArtworkView(url: track.artworkFileURL, size: compactArtworkSize)
                        .fixedSize()
                        .layoutPriority(1)

                    TrackSummary(
                        store: store,
                        minimumHeight: compactArtworkSize,
                        usesCompactLayout: true
                    )
                        .frame(minWidth: 0, maxWidth: .infinity)
                        .layoutPriority(2)
                }
            } else {
                HStack(alignment: .top, spacing: artworkSummarySpacing) {
                    AlbumArtworkView(url: track.artworkFileURL)
                        .fixedSize()
                        .layoutPriority(1)

                    TrackSummary(
                        store: store,
                        usesCompactLayout: false
                    )
                        .frame(minWidth: 0, maxWidth: .infinity)
                        .layoutPriority(2)

                    LayoutTransitionPanelDivider(
                        length: 190,
                        animatesAppearance: animatesOutputSummaryAppearance
                    )

                    OutputSummary(
                        store: store,
                        accentTextColor: readableAccentColor(store.themeColor),
                        animationNamespace: outputSummaryNamespace
                    )
                    .frame(width: 250)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                    .matchedGeometryEffect(
                        id: "default-output-summary",
                        in: outputSummaryNamespace,
                        properties: .frame,
                        anchor: .topLeading
                    )
                    .outputSummarySlide(
                        direction: 1,
                        animatesAppearance: animatesOutputSummaryAppearance
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: nowPlayingContentHeight, alignment: .topLeading)
        .padding(nowPlayingPanelPadding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: nowPlayingPanelHeight, alignment: .topLeading)
        .appGlassSurface(cornerRadius: 12)
        .animation(
            usesCompactLayout
                ? .easeOut(duration: 0.30)
                : .easeInOut(duration: 0.42),
            value: usesCompactLayout
        )
    }
}

private struct CompactOutputRatesPanel: View {
    @ObservedObject var store: SwitcherStore
    let animatesOutputSummaryAppearance: Bool
    let outputSummaryNamespace: Namespace.ID
    let sampleRatesNamespace: Namespace.ID

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CompactRatesSection(
                store: store,
                sampleRatesNamespace: sampleRatesNamespace
            )
                .frame(maxWidth: .infinity)

            LayoutTransitionPanelDivider(
                length: 126,
                animatesAppearance: animatesOutputSummaryAppearance
            )

            ZStack(alignment: .leading) {
                OutputSummary(
                    store: store,
                    accentTextColor: readableAccentColor(store.themeColor),
                    animationNamespace: outputSummaryNamespace,
                    minimumHeight: 126,
                    usesInlineSpecifications: true
                )
                .outputSummarySlide(
                    direction: 1,
                    animatesAppearance: animatesOutputSummaryAppearance
                )
            }
            .frame(width: 185, alignment: .leading)
            .clipped()
            .matchedGeometryEffect(
                id: "default-output-summary",
                in: outputSummaryNamespace,
                properties: .frame,
                anchor: .topLeading
            )
        }
        .padding(.horizontal, ratesPanelHorizontalPadding)
        .padding(.vertical, ratesPanelVerticalPadding)
        // The compact window has a fixed height. Let this final panel absorb
        // the remaining space so the window's bottom inset matches its sides.
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .appGlassSurface(cornerRadius: 12)
    }
}

private struct TrackSummary: View {
    @ObservedObject var store: SwitcherStore
    var minimumHeight: CGFloat = regularArtworkSize
    let usesCompactLayout: Bool

    private var track: MusicTrack {
        store.currentTrack
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("正在播放")
                    .font(fieldLabelFont)
                    .foregroundStyle(readableAccentColor(store.themeColor))
                    .padding(.bottom, 8)
                    .transaction { transaction in
                        transaction.animation = nil
                        transaction.disablesAnimations = true
                    }

                AnimatedTrackInfoSlot(track: track)

                HStack(spacing: 9) {
                    PlaybackMetadata(value: track.playbackState.label)
                    MetadataDivider()
                    PlaybackMetadata(value: SampleRateFormatter.string(track.sampleRate))
                    if let bitRateText {
                        MetadataDivider()
                        PlaybackMetadata(value: bitRateText)
                    }
                }
                .padding(.top, 11)
                .transaction { transaction in
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }

            Spacer(minLength: 16)

            PlayerControlStrip(
                store: store,
                isPlaying: track.playbackState == .playing,
                usesCompactLayout: usesCompactLayout
            )
        }
        .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .topLeading)
    }

    private var bitRateText: String? {
        guard let bitRate = track.bitRate,
              bitRate > 0 else {
            return nil
        }

        return "\(bitRate) kbps"
    }
}

private struct TrackInfoSnapshot: Equatable {
    let identity: String
    let title: String
    let artist: String
    let album: String

    init(track: MusicTrack) {
        identity = track.playbackIdentity
        title = track.title
        artist = track.artist
        album = track.album
    }
}

private struct AnimatedTrackInfoSlot: View {
    let track: MusicTrack

    @State private var displayedInfo: TrackInfoSnapshot?

    private let slotHeight: CGFloat = 70

    private var currentInfo: TrackInfoSnapshot {
        TrackInfoSnapshot(track: track)
    }

    private var visibleInfo: TrackInfoSnapshot {
        displayedInfo ?? currentInfo
    }

    var body: some View {
        ZStack(alignment: .leading) {
            trackInfoView(visibleInfo)
                .id(visibleInfo.identity)
                .transition(
                    .asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .trailing)),
                        removal: .opacity.combined(with: .move(edge: .leading))
                    )
                )
        }
        .frame(maxWidth: .infinity, minHeight: slotHeight, maxHeight: slotHeight, alignment: .topLeading)
        .clipped()
        .onAppear {
            guard displayedInfo == nil else {
                return
            }
            displayedInfo = currentInfo
        }
        .onChange(of: track.playbackIdentity) { _, _ in
            withAnimation(contentChangeAnimation) {
                displayedInfo = currentInfo
            }
        }
        .onChange(of: currentInfo) { _, newInfo in
            guard displayedInfo?.identity == newInfo.identity else {
                return
            }
            var transaction = Transaction()
            transaction.animation = nil
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                displayedInfo = newInfo
            }
        }
    }

    private func trackInfoView(_ info: TrackInfoSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollingTrackTitle(text: info.title, identity: info.identity)

            Text(info.artist)
                .font(trackArtistFont)
                .foregroundStyle(secondaryContentText)
                .lineLimit(1)
                .opacity(info.artist.isEmpty ? 0 : 1)
                .padding(.top, 5)

            Text(info.album)
                    .font(trackAlbumFont)
                    .foregroundStyle(tertiaryContentText)
                    .lineLimit(1)
                .opacity(info.album.isEmpty ? 0 : 1)
                .padding(.top, 2)
        }
    }
}

private struct ScrollingTrackTitle: View {
    let text: String
    let identity: String

    @State private var containerWidth: CGFloat = 0
    @State private var horizontalOffset: CGFloat = 0
    @State private var animationTask: Task<Void, Never>?
    @State private var animationGeneration = 0

    private let font = NSFont.systemFont(ofSize: trackTitleFontSize, weight: .semibold)
    private let speed: CGFloat = 28
    private let pauseDuration: TimeInterval = 1.4

    var body: some View {
        GeometryReader { geometry in
            Text(text)
                .font(.system(size: trackTitleFontSize, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .offset(x: horizontalOffset)
                .id(identity)
                .frame(width: geometry.size.width, height: 29, alignment: .leading)
                .clipped()
                .onAppear {
                    updateContainerWidth(geometry.size.width)
                }
                .onChange(of: geometry.size.width) { _, newWidth in
                    updateContainerWidth(newWidth)
                }
        }
        .frame(height: 29)
        .clipped()
        .help(text)
        .accessibilityLabel(text)
        .onChange(of: text) { _, _ in
            restartAnimation()
        }
        .onChange(of: identity) { _, _ in
            restartAnimation()
        }
        .onDisappear {
            animationGeneration += 1
            animationTask?.cancel()
            animationTask = nil
        }
    }

    private var textWidth: CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private var overflow: CGFloat {
        max(textWidth - containerWidth, 0)
    }

    private func updateContainerWidth(_ width: CGFloat) {
        guard abs(containerWidth - width) > 0.5 else {
            return
        }

        containerWidth = width
        restartAnimation()
    }

    private func restartAnimation() {
        animationGeneration += 1
        let generation = animationGeneration
        animationTask?.cancel()
        animationTask = nil

        var resetTransaction = Transaction()
        resetTransaction.animation = nil
        withTransaction(resetTransaction) {
            horizontalOffset = 0
        }

        guard containerWidth > 1 else {
            return
        }
        let travelDistance = overflow
        guard travelDistance > 1 else {
            return
        }

        let travelDuration = max(TimeInterval(travelDistance / speed), 0.8)
        animationTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(pauseDuration))
                guard generation == animationGeneration else {
                    return
                }
                withAnimation(.linear(duration: travelDuration)) {
                    horizontalOffset = -travelDistance
                }

                try await Task.sleep(for: .seconds(travelDuration + pauseDuration))
                guard generation == animationGeneration else {
                    return
                }
                withAnimation(.linear(duration: travelDuration)) {
                    horizontalOffset = 0
                }

                try await Task.sleep(for: .seconds(travelDuration))
                guard generation == animationGeneration else {
                    return
                }
                animationTask = nil
            } catch {
                return
            }
        }
    }
}

private struct AutomaticSwitchButton: View {
    let isEnabled: Bool
    let themeColor: Color
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Label("自动", systemImage: "bolt.fill")
                .font(metadataFont)
                .labelStyle(.titleAndIcon)
                .foregroundStyle(primaryContentText)
                .frame(width: 76, height: standardControlHeight)
                .unifiedControlSurface(
                    tint: isEnabled ? themeColor : neutralControlTint,
                    isEmphasized: isEnabled
                )
        }
        .buttonStyle(UnifiedPressButtonStyle())
        .unifiedHoverEffect(isHovering: isHovering)
        .onHover { isHovering = $0 }
        .animation(controlStateAnimation, value: isEnabled)
        .help(isEnabled ? "按当前曲目重新同步输出采样率" : "开启自动切换")
        .accessibilityLabel("自动切换")
        .accessibilityValue(isEnabled ? "已开启" : "已关闭")
    }
}

private struct OutputSummary: View {
    @ObservedObject var store: SwitcherStore
    let accentTextColor: Color
    let animationNamespace: Namespace.ID
    var minimumHeight: CGFloat = 210
    var usesInlineSpecifications = false

    private var device: AudioDevice? {
        store.visibleDefaultDevice
    }

    var body: some View {
        content
        .padding(.leading, usesInlineSpecifications ? 8 : 0)
        .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.26), value: usesInlineSpecifications)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("默认输出")
                .font(fieldLabelFont)
                .foregroundStyle(tertiaryContentText)
                .padding(.bottom, usesInlineSpecifications ? 9 : 12)
                .matchedGeometryEffect(
                    id: "default-output-label",
                    in: animationNamespace,
                    properties: .position,
                    anchor: .leading
                )

            if let device {
                Text(SampleRateFormatter.string(device.currentSampleRate))
                    .font(outputRateFont)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: device.currentSampleRate))
                    .animation(contentChangeAnimation, value: device.currentSampleRate)
                    .matchedGeometryEffect(
                        id: "default-output-rate",
                        in: animationNamespace,
                        properties: .position,
                        anchor: .leading
                    )

                specifications(for: device)
                    .padding(.top, usesInlineSpecifications ? 11 : 18)
                    .animation(controlStateAnimation, value: device.name)
                    .animation(controlStateAnimation, value: device.transportFormatDescription)
                    .animation(.easeInOut(duration: 0.26), value: usesInlineSpecifications)

                if !device.supportsSampleRateSwitching {
                    Text("设备不支持自动切换")
                        .font(metadataFont)
                        .foregroundStyle(accentTextColor)
                        .padding(.top, 16)
                }
            } else {
                Label("没有输出设备", systemImage: "speaker.slash")
                    .foregroundStyle(secondaryContentText)
            }
        }
    }

    @ViewBuilder
    private func specifications(for device: AudioDevice) -> some View {
        if usesInlineSpecifications {
            VStack(alignment: .leading, spacing: 9) {
                OutputSpecification(
                    title: "输出设备",
                    value: device.name,
                    animationNamespace: animationNamespace,
                    animationID: "output-device",
                    horizontal: true
                )
                OutputFormatSpecification(
                    device: device,
                    animationNamespace: animationNamespace,
                    horizontal: true
                )
            }
        } else {
            VStack(alignment: .leading, spacing: 18) {
                OutputSpecification(
                    title: "输出设备",
                    value: device.name,
                    animationNamespace: animationNamespace,
                    animationID: "output-device"
                )
                OutputFormatSpecification(
                    device: device,
                    animationNamespace: animationNamespace
                )
            }
        }
    }
}

private struct OutputFormatSpecification: View {
    let device: AudioDevice
    let animationNamespace: Namespace.ID
    var horizontal = false

    var body: some View {
        Group {
            if horizontal {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    titleText
                        .frame(width: 52, alignment: .leading)
                    content
                }
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    titleText
                    content
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var content: some View {
        Text(device.transportFormatDescription)
            .font(fieldValueFont)
            .foregroundStyle(primaryContentText)
            .lineLimit(1)
            .id(device.transportFormatDescription)
            .transition(.opacity)
            .matchedGeometryEffect(
                id: "output-format-value",
                in: animationNamespace,
                properties: .position,
                anchor: .leading
            )
    }

    private var titleText: some View {
        Text("传输格式")
            .font(fieldLabelFont)
            .foregroundStyle(tertiaryContentText)
            .matchedGeometryEffect(
                id: "output-format-title",
                in: animationNamespace,
                properties: .position,
                anchor: .leading
            )
    }
}

private struct OutputSpecification: View {
    let title: String
    let value: String
    let animationNamespace: Namespace.ID
    let animationID: String
    var horizontal = false

    var body: some View {
        Group {
            if horizontal {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    titleText
                        .frame(width: 52, alignment: .leading)
                    valueText
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    titleText
                    valueText
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var titleText: some View {
        Text(title)
            .font(fieldLabelFont)
            .foregroundStyle(tertiaryContentText)
            .matchedGeometryEffect(
                id: "\(animationID)-title",
                in: animationNamespace,
                properties: .position,
                anchor: .leading
            )
    }

    private var valueText: some View {
        Text(value)
            .font(fieldValueFont)
            .foregroundStyle(primaryContentText)
            .lineLimit(1)
            .id(value)
            .transition(.opacity)
            .help(value)
            .matchedGeometryEffect(
                id: "\(animationID)-value",
                in: animationNamespace,
                properties: .position,
                anchor: .leading
            )
    }
}

private struct AlbumArtworkView: View {
    let url: URL?
    var size = regularArtworkSize

    @State private var displayedImage: NSImage?
    @State private var displayedURL: URL?
    @State private var fallbackTask: Task<Void, Never>?

    private let transitionDuration = 0.24
    private let fallbackDelay: Duration = .milliseconds(320)

    var body: some View {
        ZStack {
            placeholder
                .opacity(displayedImage == nil ? 1 : 0)

            if let displayedImage {
                Image(nsImage: displayedImage)
                    .resizable()
                    .scaledToFill()
                    .id(displayedURL?.absoluteString ?? "album-artwork")
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(.white.opacity(0.1), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.26), radius: 12, y: 6)
        .onAppear {
            updateDisplayedImage(animated: false)
        }
        .onChange(of: url) { _, _ in
            updateDisplayedImage(animated: true)
        }
        .onDisappear {
            fallbackTask?.cancel()
        }
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(.thinMaterial)
            Image(systemName: "music.note")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    private func updateDisplayedImage(animated: Bool) {
        fallbackTask?.cancel()

        if let image = ArtworkImageCache.image(at: url) {
            setDisplayedImage(image, sourceURL: url, animated: animated)
            return
        }

        fallbackTask = Task { @MainActor in
            do {
                try await Task.sleep(for: fallbackDelay)
                guard !Task.isCancelled else {
                    return
                }
                setDisplayedImage(nil, sourceURL: url, animated: animated)
            } catch {
                return
            }
        }
    }

    private func setDisplayedImage(_ image: NSImage?, sourceURL: URL?, animated: Bool) {
        let updates = {
            displayedImage = image
            displayedURL = image == nil ? nil : sourceURL
        }

        if animated {
            withAnimation(.easeInOut(duration: transitionDuration), updates)
        } else {
            updates()
        }
    }
}

private struct PlaybackMetadata: View {
    let value: String

    var body: some View {
            Text(value)
            .font(metadataFont)
            .foregroundStyle(secondaryContentText)
            .lineLimit(1)
    }
}

private struct MetadataDivider: View {
    var body: some View {
        Circle()
            .fill(Color.white.opacity(0.38))
            .frame(width: 3, height: 3)
    }
}

private struct PanelDivider: View {
    enum Axis {
        case horizontal
        case vertical
    }

    let axis: Axis
    var length: CGFloat? = nil

    var body: some View {
        Rectangle()
            .fill(panelDividerColor)
            .frame(
                width: axis == .vertical ? 1 : length,
                height: axis == .horizontal ? 1 : length
            )
            .frame(
                maxWidth: axis == .horizontal && length == nil ? .infinity : nil,
                maxHeight: axis == .vertical && length == nil ? .infinity : nil
            )
            .allowsHitTesting(false)
    }
}

private struct LayoutTransitionPanelDivider: View {
    let length: CGFloat
    let animatesAppearance: Bool

    @State private var isVisible: Bool

    init(length: CGFloat, animatesAppearance: Bool) {
        self.length = length
        self.animatesAppearance = animatesAppearance
        _isVisible = State(initialValue: !animatesAppearance)
    }

    var body: some View {
        PanelDivider(axis: .vertical, length: length)
            .opacity(isVisible ? 1 : 0)
            .transition(
                .opacity.animation(panelDividerLayoutAnimation)
            )
            .task {
                guard animatesAppearance else {
                    isVisible = true
                    return
                }

                isVisible = false
                try? await Task.sleep(for: panelDividerAppearanceDelay)
                guard !Task.isCancelled else {
                    return
                }

                withAnimation(panelDividerLayoutAnimation) {
                    isVisible = true
                }
            }
    }
}

private struct PlayerControlStrip: View {
    @ObservedObject var store: SwitcherStore
    let isPlaying: Bool
    let usesCompactLayout: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            PlaybackControls(
                isPlaying: isPlaying,
                themeColor: Color(nsColor: store.themeColor),
                previous: store.previousTrack,
                togglePlayback: store.togglePlayback,
                next: store.nextTrack
            )
            .layoutPriority(3)

            Spacer(minLength: 14)

            Color.clear
                .frame(width: 76, height: standardControlHeight)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: AutomaticSwitchButtonPlacementKey.self,
                            value: AutomaticSwitchButtonPlacement(
                                frame: proxy.frame(
                                    in: .named(automaticSwitchButtonCoordinateSpace)
                                ),
                                usesCompactLayout: usesCompactLayout
                            )
                        )
                    }
                }
                .accessibilityHidden(true)
                .layoutPriority(3)
        }
    }
}

private struct PlaybackControls: View {
    let isPlaying: Bool
    let themeColor: Color
    let previous: () -> Void
    let togglePlayback: () -> Void
    let next: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            PlayerButton(
                systemImage: "backward.fill",
                size: 14,
                tint: neutralControlTint,
                isEmphasized: false,
                action: previous
            )

            PlayerButton(
                systemImage: isPlaying ? "pause.fill" : "play.fill",
                size: 17,
                tint: themeColor,
                isEmphasized: true,
                action: togglePlayback
            )

            PlayerButton(
                systemImage: "forward.fill",
                size: 14,
                tint: neutralControlTint,
                isEmphasized: false,
                action: next
            )
        }
    }
}

private struct PlayerButton: View {
    let systemImage: String
    let size: CGFloat
    let tint: Color
    let isEmphasized: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(
                    isEmphasized
                        ? Color.white.opacity(0.96)
                        : primaryContentText
                )
                .id(systemImage)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                .frame(width: standardControlWidth, height: standardControlHeight)
                .unifiedControlSurface(tint: tint, isEmphasized: isEmphasized)
        }
        .buttonStyle(UnifiedPressButtonStyle())
        .unifiedHoverEffect(isHovering: isHovering)
        .onHover { isHovering = $0 }
        .animation(controlStateAnimation, value: systemImage)
        .padding(.vertical, 8)
    }
}

private struct RatesPanel: View {
    @ObservedObject var store: SwitcherStore
    var fillsAvailableHeight = false
    let sampleRatesNamespace: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("输出采样率")
                .font(sectionTitleFont)

            SampleRateContent(store: store)
        }
        .matchedGeometryEffect(
            id: "sample-rate-section",
            in: sampleRatesNamespace,
            properties: .position,
            anchor: .topLeading
        )
        .padding(.horizontal, ratesPanelHorizontalPadding)
        .padding(.vertical, ratesPanelVerticalPadding)
        .frame(
            maxWidth: .infinity,
            maxHeight: fillsAvailableHeight ? .infinity : nil,
            alignment: .topLeading
        )
        .appGlassSurface(cornerRadius: 12)
    }
}

private struct CompactRatesSection: View {
    @ObservedObject var store: SwitcherStore
    let sampleRatesNamespace: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("输出采样率")
                .font(sectionTitleFont)
                .foregroundStyle(primaryContentText)

            SampleRateContent(store: store, usesTwoRows: true)
        }
        .matchedGeometryEffect(
            id: "sample-rate-section",
            in: sampleRatesNamespace,
            properties: .position,
            anchor: .topLeading
        )
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .topLeading)
    }
}

private struct SampleRateContent: View {
    @ObservedObject var store: SwitcherStore
    var usesTwoRows = false

    var body: some View {
        if let device = store.visibleDefaultDevice {
            SampleRateControls(
                device: device,
                themeColor: Color(nsColor: store.themeColor),
                usesTwoRows: usesTwoRows,
                setSampleRate: store.setSampleRate
            )
        } else {
            Text("连接输出设备后可手动选择采样率。")
                .foregroundStyle(secondaryContentText)
        }
    }
}

private struct SampleRateControls: View {
    let device: AudioDevice
    let themeColor: Color
    let usesTwoRows: Bool
    let setSampleRate: (Double) -> Void

    @ViewBuilder
    var body: some View {
        if usesTwoRows {
            SampleRateGrid(
                device: device,
                themeColor: themeColor,
                setSampleRate: setSampleRate
            )
        } else {
            SampleRateRow(
                device: device,
                themeColor: themeColor,
                setSampleRate: setSampleRate
            )
        }
    }
}

private struct SampleRateGrid: View {
    let device: AudioDevice
    let themeColor: Color
    let setSampleRate: (Double) -> Void

    private let columnSpacing: CGFloat = 10
    private let rowSpacing: CGFloat = 14
    private let minimumSlotWidth: CGFloat = 96

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(
                .flexible(minimum: minimumSlotWidth),
                spacing: columnSpacing
            ),
            count: twoRowColumnCount
        )
    }

    @ViewBuilder
    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: rowSpacing) {
            ForEach(device.availableSampleRates, id: \.self) { sampleRate in
                SampleRateButton(
                    sampleRate: sampleRate,
                    isCurrent: isCurrent(sampleRate),
                    themeColor: themeColor
                ) {
                    setSampleRate(sampleRate)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func isCurrent(_ sampleRate: Double) -> Bool {
        abs(device.currentSampleRate - sampleRate) < 1
    }

    private var twoRowColumnCount: Int {
        let count = device.availableSampleRates.count
        guard count > 3 else {
            return max(count, 1)
        }

        return min(Int(ceil(Double(count) / 2)), 4)
    }
}

private struct SampleRateRow: View {
    let device: AudioDevice
    let themeColor: Color
    let setSampleRate: (Double) -> Void

    private let slotCount = 9
    private let fixedSlotWidth: CGFloat = 150

    var body: some View {
        let layout = rateLayout()
        let slotCount = layout.visible.count + (layout.overflow.isEmpty ? 0 : 1)
        let usesFlexibleSlots = slotCount >= 5

        HStack(spacing: 10) {
            ForEach(layout.visible, id: \.self) { sampleRate in
                SampleRateButton(
                    sampleRate: sampleRate,
                    isCurrent: isCurrent(sampleRate),
                    themeColor: themeColor
                ) {
                    setSampleRate(sampleRate)
                }
                .sampleRateSlotFrame(
                    usesFlexibleSlots: usesFlexibleSlots,
                    fixedWidth: fixedSlotWidth
                )
                .frame(height: standardControlHeight)
            }

            if !layout.overflow.isEmpty {
                SampleRateOverflowMenu(
                    sampleRates: layout.overflow,
                    currentSampleRate: device.currentSampleRate,
                    themeColor: themeColor,
                    setSampleRate: setSampleRate
                )
                .sampleRateSlotFrame(
                    usesFlexibleSlots: usesFlexibleSlots,
                    fixedWidth: fixedSlotWidth
                )
                .frame(height: standardControlHeight)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: standardControlHeight)
    }

    private func rateLayout() -> (visible: [Double], overflow: [Double]) {
        let rates = device.availableSampleRates

        guard rates.count > slotCount else {
            return (rates, [])
        }

        let visibleCount = max(slotCount - 1, 1)
        var visible = Array(rates.prefix(visibleCount))

        if let current = rates.first(where: isCurrent),
           !visible.contains(where: isCurrent) {
            visible[visible.count - 1] = current
            visible.sort()
        }

        let overflow = rates.filter { rate in
            !visible.contains { abs($0 - rate) < 1 }
        }
        return (visible, overflow)
    }

    private func isCurrent(_ sampleRate: Double) -> Bool {
        abs(device.currentSampleRate - sampleRate) < 1
    }
}

private extension View {
    @ViewBuilder
    func sampleRateSlotFrame(
        usesFlexibleSlots: Bool,
        fixedWidth: CGFloat
    ) -> some View {
        if usesFlexibleSlots {
            frame(maxWidth: .infinity)
        } else {
            frame(width: fixedWidth)
        }
    }
}

private struct SampleRateOverflowMenu: View {
    let sampleRates: [Double]
    let currentSampleRate: Double
    let themeColor: Color
    let setSampleRate: (Double) -> Void

    @State private var isPresented = false
    @State private var isHovering = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(primaryContentText)
                .frame(maxWidth: .infinity)
                .frame(height: standardControlHeight)
                .unifiedControlSurface(tint: neutralControlTint, isEmphasized: false)
        }
        .buttonStyle(UnifiedPressButtonStyle())
        .unifiedHoverEffect(isHovering: isHovering)
        .onHover { isHovering = $0 }
        .frame(maxWidth: .infinity)
        .help("更多采样率")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(spacing: 6) {
                ForEach(sampleRates, id: \.self) { sampleRate in
                    SampleRatePopoverButton(
                        sampleRate: sampleRate,
                        isCurrent: abs(currentSampleRate - sampleRate) < 1,
                        themeColor: themeColor
                    ) {
                        setSampleRate(sampleRate)
                        isPresented = false
                    }
                }
            }
            .frame(width: 150)
            .padding(8)
        }
    }
}

private struct SampleRateButton: View {
    let sampleRate: Double
    let isCurrent: Bool
    let themeColor: Color
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(SampleRateFormatter.string(sampleRate))
                    .font(.system(size: sampleRateButtonFontSize, weight: isCurrent ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)
                if isCurrent {
                    Image(systemName: "checkmark.circle.fill")
                        .imageScale(.small)
                        .transition(.opacity.combined(with: .scale(scale: 0.86)))
                }
            }
            .foregroundStyle(
                isCurrent
                    ? Color.white.opacity(0.96)
                    : primaryContentText
            )
            .frame(maxWidth: .infinity)
            .frame(height: standardControlHeight)
            .unifiedControlSurface(
                tint: isCurrent ? themeColor : neutralControlTint,
                isEmphasized: isCurrent
            )
        }
        .buttonStyle(UnifiedPressButtonStyle())
        .unifiedHoverEffect(isHovering: isHovering)
        .onHover { isHovering = $0 }
        .animation(controlStateAnimation, value: isCurrent)
    }
}

private struct SampleRatePopoverButton: View {
    let sampleRate: Double
    let isCurrent: Bool
    let themeColor: Color
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(SampleRateFormatter.string(sampleRate))
                    .font(.system(size: sampleRateButtonFontSize, weight: isCurrent ? .semibold : .regular))
                if isCurrent {
                    Image(systemName: "checkmark.circle.fill")
                        .imageScale(.small)
                        .transition(.opacity.combined(with: .scale(scale: 0.86)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .frame(height: 34)
            .foregroundStyle(
                isCurrent
                    ? Color.white.opacity(0.96)
                    : primaryContentText
            )
            .background(
                isCurrent ? themeColor.opacity(0.9) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(UnifiedPressButtonStyle())
        .unifiedHoverEffect(isHovering: isHovering, cornerRadius: 7)
        .onHover { isHovering = $0 }
        .animation(controlStateAnimation, value: isCurrent)
    }
}

private struct UnifiedPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.965 : 1)
            .offset(y: configuration.isPressed ? 1 : 0)
            .brightness(configuration.isPressed ? -0.035 : 0)
            .saturation(configuration.isPressed ? 0.92 : 1)
            .shadow(
                color: .black.opacity(configuration.isPressed ? 0.04 : 0),
                radius: configuration.isPressed ? 1 : 0,
                y: configuration.isPressed ? 0 : 0
            )
            .animation(
                configuration.isPressed
                    ? .easeOut(duration: 0.08)
                    : .spring(response: 0.22, dampingFraction: 0.72),
                value: configuration.isPressed
            )
    }
}

private struct UnifiedControlSurfaceModifier: ViewModifier {
    let tint: Color
    let isEmphasized: Bool

    func body(content: Content) -> some View {
        if isEmphasized {
            content
                .background(
                    tint.opacity(0.92),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(.white.opacity(0.2), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                .contentShape(RoundedRectangle(cornerRadius: 8))
                .animation(controlStateAnimation, value: isEmphasized)
        } else {
            content
                .background(
                    .ultraThinMaterial,
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.white.opacity(0.035))
                        .allowsHitTesting(false)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                .contentShape(RoundedRectangle(cornerRadius: 8))
                .animation(controlStateAnimation, value: isEmphasized)
        }
    }
}

private struct AppGlassSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.usesLightGlass) private var usesLightGlass

    func body(content: Content) -> some View {
        content
            .background(
                usesLightGlass
                    ? Color.white.opacity(0.1)
                    : Color.black.opacity(0.1),
                in: RoundedRectangle(cornerRadius: cornerRadius)
            )
            .background(
                usesLightGlass ? .thinMaterial : .ultraThinMaterial,
                in: RoundedRectangle(cornerRadius: cornerRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
    }
}

private struct UnifiedHoverModifier: ViewModifier {
    let isHovering: Bool
    let cornerRadius: CGFloat
    let showsShadow: Bool

    func body(content: Content) -> some View {
        content
            .brightness(isHovering ? 0.055 : 0)
            .shadow(
                color: .black.opacity(isHovering && showsShadow ? 0.16 : 0),
                radius: isHovering && showsShadow ? 5 : 0,
                y: isHovering && showsShadow ? 2 : 0
            )
            .animation(.easeOut(duration: 0.12), value: isHovering)
    }
}

private extension View {
    func unifiedControlSurface(tint: Color, isEmphasized: Bool) -> some View {
        modifier(
            UnifiedControlSurfaceModifier(
                tint: tint,
                isEmphasized: isEmphasized
            )
        )
    }

    func appGlassSurface(cornerRadius: CGFloat) -> some View {
        modifier(AppGlassSurfaceModifier(cornerRadius: cornerRadius))
    }

    func unifiedHoverEffect(
        isHovering: Bool,
        cornerRadius: CGFloat = 8,
        showsShadow: Bool = true
    ) -> some View {
        modifier(
            UnifiedHoverModifier(
                isHovering: isHovering,
                cornerRadius: cornerRadius,
                showsShadow: showsShadow
            )
        )
    }

}
