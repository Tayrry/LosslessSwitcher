import AppKit
import Combine
import Foundation

@MainActor
final class SwitcherStore: ObservableObject {
    @Published private(set) var defaultDevice: AudioDevice?
    @Published private(set) var currentTrack: MusicTrack = .stopped
    @Published private(set) var lastMessage = "已就绪"
    @Published private(set) var themeColor = NSColor.controlAccentColor
    @Published private(set) var usesLightGlass = false
    @Published var automaticSwitchingEnabled: Bool {
        didSet {
            UserDefaults.standard.set(
                automaticSwitchingEnabled,
                forKey: Self.automaticSwitchingEnabledDefaultsKey
            )
            if automaticSwitchingEnabled {
                resyncAutomaticSwitching()
            } else {
                clearAutomaticDisplayHold()
                cancelPendingAutomaticSwitch()
            }
        }
    }
    @Published var switchOnlyWhilePlaying: Bool {
        didSet {
            UserDefaults.standard.set(
                switchOnlyWhilePlaying,
                forKey: Self.switchOnlyWhilePlayingDefaultsKey
            )
        }
    }
    @Published var menuBarDisplayMode: MenuBarDisplayMode {
        didSet {
            UserDefaults.standard.set(
                menuBarDisplayMode.rawValue,
                forKey: Self.menuBarDisplayModeDefaultsKey
            )
        }
    }

    private let audioService: AudioDeviceServicing
    private let musicService: MusicNowPlayingServicing
    private var timer: Timer?
    private var manuallyOverriddenTrackIdentity: String?
    private var lastArtworkURL: URL?
    private var artworkLoadTask: Task<Void, Never>?
    private var artworkLoadIdentity: String?
    private var missingArtworkIdentity: String?
    private var artworkAnalysisTask: Task<Void, Never>?
    private var previousTrackIdentity: String?
    private var lastTrackIdentityChangeDate: Date?
    private var refreshRevision = 0
    private var refreshInFlight = false
    private var refreshPending = false
    private var sampleRateRequestRevision = 0
    private var sampleRateWriteInFlight = false
    private var queuedSampleRateRequest: SampleRateRequest?
    private var requestedSampleRate: Double?
    private var requestedBitDepth: Int?
    private var lastAutomaticTrackIdentity: String?
    private var lastAutomaticOutputTarget: AutomaticOutputTarget?
    private var heldAutomaticDisplayTarget: AutomaticOutputTarget?
    private var heldAutomaticDisplayTargetDate: Date?
    private var automaticSwitchGeneration = 0
    private var pendingAutomaticSwitchTask: Task<Void, Never>?
    private var pendingAutomaticTrackIdentity: String?
    private var pendingAutomaticOutputTarget: AutomaticOutputTarget?
    private var pendingAutomaticGeneration: Int?
    private static let automaticSwitchingEnabledDefaultsKey = "automaticSwitchingEnabled"
    private static let switchOnlyWhilePlayingDefaultsKey = "switchOnlyWhilePlaying"
    private static let menuBarDisplayModeDefaultsKey = "menuBarDisplayMode"
    private static let automaticSwitchConfirmationDelay: Duration = .milliseconds(700)
    private static let automaticSwitchSecondaryConfirmationDelay: Duration = .milliseconds(260)
    private static let minimumAutomaticSampleRate = 32_000.0
    private static let transientTrackReversionWindow: TimeInterval = 1.2
    private static let automaticDisplayHoldWindow: TimeInterval = 1.8

    private struct RefreshSnapshot: Sendable {
        let device: AudioDevice?
        let track: MusicTrack?
        let deviceError: String?
        let trackError: String?
    }

    private struct DeviceRefreshResult: Sendable {
        let device: AudioDevice?
        let error: String?
    }

    private struct TrackRefreshResult: Sendable {
        let track: MusicTrack?
        let error: String?
    }

    private struct SampleRateRequest: Sendable {
        let revision: Int
        let sampleRate: Double
        let bitDepth: Int?
        let device: AudioDevice
        let manualOverrideIdentity: String?
        let automaticTrackIdentity: String?
        let automaticGeneration: Int?
    }

    private enum SampleRateWriteResult: Sendable {
        case success(AudioDevice)
        case skipped(AudioDevice?)
        case failure(String)
    }

    private struct AutomaticOutputTarget: Equatable, Sendable {
        let sampleRate: Double
        let bitDepth: Int?

        func isEquivalent(to other: AutomaticOutputTarget) -> Bool {
            abs(sampleRate - other.sampleRate) < 1 && bitDepth == other.bitDepth
        }

        func matches(_ device: AudioDevice) -> Bool {
            let sampleRateMatches = abs(device.currentSampleRate - sampleRate) < 1
            let bitDepthMatches = bitDepth.map { device.currentBitDepth == $0 } ?? true
            return sampleRateMatches && bitDepthMatches
        }
    }

    var menuBarSymbolName: String {
        automaticSwitchingEnabled ? "waveform.circle.fill" : "waveform.circle"
    }

    var menuBarSampleRate: String {
        SampleRateFormatter.string(visibleDefaultDevice?.currentSampleRate)
    }

    var visibleDefaultDevice: AudioDevice? {
        guard let defaultDevice else {
            return nil
        }

        guard let target = automaticDisplayTarget(for: defaultDevice) else {
            return defaultDevice
        }

        return defaultDevice.updatingOutputFormat(
            sampleRate: target.sampleRate,
            bitDepth: target.bitDepth
        )
    }

    init(audioService: AudioDeviceServicing, musicService: MusicNowPlayingServicing) {
        let defaults = UserDefaults.standard
        let initialDevice = try? audioService.defaultOutputDevice()
        automaticSwitchingEnabled = defaults.object(
            forKey: Self.automaticSwitchingEnabledDefaultsKey
        ) as? Bool ?? true
        switchOnlyWhilePlaying = defaults.object(
            forKey: Self.switchOnlyWhilePlayingDefaultsKey
        ) as? Bool ?? true
        let savedDisplayMode = defaults.string(
            forKey: Self.menuBarDisplayModeDefaultsKey
        )
        menuBarDisplayMode = MenuBarDisplayMode(rawValue: savedDisplayMode ?? "") ?? .icon
        defaultDevice = initialDevice
        self.audioService = audioService
        self.musicService = musicService
        refresh()
        startPolling()
    }

    deinit {
        MainActor.assumeIsolated {
            timer?.invalidate()
            artworkLoadTask?.cancel()
            artworkAnalysisTask?.cancel()
            pendingAutomaticSwitchTask?.cancel()
        }
    }

    private func startPolling() {
        guard timer == nil else {
            return
        }

        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    func refresh() {
        refreshRevision += 1

        guard !refreshInFlight else {
            refreshPending = true
            return
        }

        beginRefresh(revision: refreshRevision)
    }

    private func beginRefresh(revision: Int) {
        refreshInFlight = true

        let audioService = audioService
        let musicService = musicService

        Task.detached(priority: .userInitiated) {
            async let deviceWork = Self.readDevice(using: audioService)
            async let trackWork = Self.readTrack(using: musicService)
            let deviceResult = await deviceWork
            let trackResult = await trackWork

            let snapshot = RefreshSnapshot(
                device: deviceResult.device,
                track: trackResult.track,
                deviceError: deviceResult.error,
                trackError: trackResult.error
            )

            await MainActor.run { [weak self] in
                self?.finishRefresh(snapshot, revision: revision)
            }
        }
    }

    nonisolated private static func readDevice(
        using service: any AudioDeviceServicing
    ) -> DeviceRefreshResult {
        do {
            return DeviceRefreshResult(
                device: try service.defaultOutputDevice(),
                error: nil
            )
        } catch {
            return DeviceRefreshResult(device: nil, error: error.localizedDescription)
        }
    }

    nonisolated private static func readTrack(
        using service: any MusicNowPlayingServicing
    ) -> TrackRefreshResult {
        do {
            return TrackRefreshResult(
                track: try service.currentTrack(),
                error: nil
            )
        } catch {
            return TrackRefreshResult(track: nil, error: error.localizedDescription)
        }
    }

    private func finishRefresh(_ snapshot: RefreshSnapshot, revision: Int) {
        refreshInFlight = false

        if revision == refreshRevision {
            let nextTrack = snapshot.track ?? .stopped
            updateCurrentTrack(nextTrack)

            if defaultDevice != snapshot.device {
                defaultDevice = snapshot.device
            }
            loadArtworkIfNeeded(for: currentTrack)

            if let error = snapshot.trackError ?? snapshot.deviceError {
                setLastMessage(error)
            }

            applyAutomaticSwitchIfNeeded()
        }

        if refreshPending {
            refreshPending = false
            beginRefresh(revision: refreshRevision)
        }
    }

    private func setLastMessage(_ message: String) {
        guard lastMessage != message else {
            return
        }
        lastMessage = message
    }

    private func updateThemeColor(
        for artworkURL: URL?,
        precomputedComponents: ArtworkThemeColor.Components? = nil,
        didPrecomputeComponents: Bool = false
    ) {
        guard artworkURL != lastArtworkURL || didPrecomputeComponents else {
            return
        }

        artworkAnalysisTask?.cancel()
        lastArtworkURL = artworkURL
        guard let artworkURL else {
            applyThemeComponents(nil)
            return
        }

        if didPrecomputeComponents {
            applyThemeComponents(precomputedComponents)
            return
        }

        artworkAnalysisTask = Task.detached(priority: .utility) {
            let components = ArtworkThemeColor.extract(from: artworkURL)
            guard !Task.isCancelled else {
                return
            }

            await MainActor.run { [weak self] in
                guard let self, self.lastArtworkURL == artworkURL else {
                    return
                }
                self.applyThemeComponents(components)
            }
        }
    }

    private func applyThemeComponents(_ components: ArtworkThemeColor.Components?) {
        let nextColor: NSColor
        let nextUsesLightGlass: Bool

        if let components {
            nextColor = NSColor(
                red: components.red,
                green: components.green,
                blue: components.blue,
                alpha: 1
            )
            nextUsesLightGlass = components.usesLightGlass
        } else {
            nextColor = .controlAccentColor
            nextUsesLightGlass = false
        }

        if !themeColor.isVisuallyClose(to: nextColor) {
            themeColor = nextColor
        }
        if usesLightGlass != nextUsesLightGlass {
            usesLightGlass = nextUsesLightGlass
        }
    }

    private func loadArtworkIfNeeded(for track: MusicTrack) {
        guard track.playbackState != .stopped else {
            artworkLoadTask?.cancel()
            artworkLoadTask = nil
            artworkLoadIdentity = nil
            missingArtworkIdentity = nil
            updateThemeColor(for: nil)
            return
        }

        if let artworkURL = track.artworkFileURL {
            artworkLoadTask?.cancel()
            artworkLoadTask = nil
            artworkLoadIdentity = nil
            missingArtworkIdentity = nil
            updateThemeColor(for: artworkURL)
            return
        }

        let identity = track.playbackIdentity
        guard missingArtworkIdentity != identity else {
            updateThemeColor(for: nil)
            return
        }

        guard artworkLoadIdentity != identity else {
            return
        }

        artworkLoadTask?.cancel()
        artworkLoadIdentity = identity

        let musicService = musicService
        artworkLoadTask = Task.detached(priority: .userInitiated) {
            let artworkURL = musicService.artworkFileURL(for: track)
            guard !Task.isCancelled else {
                return
            }

            let themeComponents: ArtworkThemeColor.Components?
            if let artworkURL {
                ArtworkImageCache.preload(at: artworkURL)
                themeComponents = ArtworkThemeColor.extract(from: artworkURL)
            } else {
                themeComponents = nil
            }
            guard !Task.isCancelled else {
                return
            }

            await MainActor.run { [weak self] in
                guard let self,
                      self.artworkLoadIdentity == identity,
                      self.currentTrack.playbackIdentity == identity else {
                    return
                }

                self.artworkLoadTask = nil
                self.artworkLoadIdentity = nil

                guard let artworkURL else {
                    self.missingArtworkIdentity = identity
                    self.updateThemeColor(for: nil)
                    return
                }

                self.missingArtworkIdentity = nil
                if self.currentTrack.artworkFileURL != artworkURL {
                    var updatedTrack = self.currentTrack
                    updatedTrack.artworkFileURL = artworkURL
                    self.currentTrack = updatedTrack
                }
                self.updateThemeColor(
                    for: artworkURL,
                    precomputedComponents: themeComponents,
                    didPrecomputeComponents: true
                )
            }
        }
    }

    func setSampleRate(_ sampleRate: Double) {
        cancelPendingAutomaticSwitch()
        clearAutomaticDisplayHold()
        applySampleRate(
            sampleRate,
            bitDepth: preferredAutomaticBitDepth(for: defaultDevice),
            isManualOverride: true
        )
    }

    func setBitDepth(_ bitDepth: Int) {
        guard let device = defaultDevice else {
            setLastMessage("当前没有选择默认输出设备。")
            return
        }

        let audioService = audioService
        Task.detached(priority: .userInitiated) {
            let result: Result<AudioDevice, Error>
            do {
                try audioService.setBitDepth(bitDepth, forDeviceID: device.id)
                result = .success(try audioService.defaultOutputDevice())
            } catch {
                result = .failure(error)
            }

            await MainActor.run { [weak self] in
                switch result {
                case .success(let refreshedDevice):
                    if self?.defaultDevice != refreshedDevice {
                        self?.defaultDevice = refreshedDevice
                    }
                    self?.setLastMessage("已将 \(device.name) 切换到 \(bitDepth)-bit。")
                case .failure(let error):
                    self?.setLastMessage(error.localizedDescription)
                }
            }
        }
    }

    func resyncAutomaticSwitching() {
        manuallyOverriddenTrackIdentity = nil
        requestedSampleRate = nil
        requestedBitDepth = nil
        lastAutomaticTrackIdentity = nil
        lastAutomaticOutputTarget = nil
        rememberAutomaticDisplayTargetIfAvailable(device: defaultDevice)
        automaticSwitchGeneration += 1
        cancelPendingAutomaticSwitch()
        applyAutomaticSwitchIfNeeded(force: true)
    }

    private func updateCurrentTrack(_ nextTrack: MusicTrack) {
        guard currentTrack != nextTrack else {
            return
        }

        let currentIdentity = currentTrack.playbackIdentity
        let nextIdentity = nextTrack.playbackIdentity
        if currentIdentity != nextIdentity {
            guard !isTransientTrackReversion(nextTrack) else {
                return
            }

            rememberAutomaticDisplayTargetIfAvailable(device: defaultDevice)
            previousTrackIdentity = currentIdentity
            lastTrackIdentityChangeDate = Date()
            invalidateAutomaticRequestsForTrackChange()
            manuallyOverriddenTrackIdentity = nil
        }
        currentTrack = nextTrack
    }

    private func isTransientTrackReversion(_ nextTrack: MusicTrack) -> Bool {
        guard nextTrack.playbackState != .stopped,
              previousTrackIdentity == nextTrack.playbackIdentity,
              let lastTrackIdentityChangeDate else {
            return false
        }

        return Date().timeIntervalSince(lastTrackIdentityChangeDate)
            < Self.transientTrackReversionWindow
    }

    private func invalidateAutomaticRequestsForTrackChange() {
        automaticSwitchGeneration += 1
        cancelPendingAutomaticSwitch()
        lastAutomaticTrackIdentity = nil
        lastAutomaticOutputTarget = nil

        guard queuedSampleRateRequest?.automaticTrackIdentity != nil else {
            return
        }

        if queuedSampleRateRequest?.revision == sampleRateRequestRevision {
            requestedSampleRate = nil
            requestedBitDepth = nil
        }
        queuedSampleRateRequest = nil
    }

    private func rememberAutomaticDisplayTargetIfAvailable(device: AudioDevice?) {
        guard automaticSwitchingEnabled,
              let device,
              let sampleRate = currentTrack.sampleRate,
              isValidAutomaticSampleRate(sampleRate),
              device.availableSampleRates.contains(where: { abs($0 - sampleRate) < 1 }) else {
            return
        }

        heldAutomaticDisplayTarget = AutomaticOutputTarget(
            sampleRate: sampleRate,
            bitDepth: preferredAutomaticBitDepth(for: device)
        )
        heldAutomaticDisplayTargetDate = Date()
    }

    private func clearAutomaticDisplayHold() {
        heldAutomaticDisplayTarget = nil
        heldAutomaticDisplayTargetDate = nil
    }

    private func applySampleRate(
        _ sampleRate: Double,
        bitDepth: Int?,
        isManualOverride: Bool,
        device requestDevice: AudioDevice? = nil
    ) {
        guard let device = requestDevice ?? defaultDevice else {
            setLastMessage("当前没有选择默认输出设备。")
            return
        }

        let overrideIdentity = isManualOverride ? currentTrack.playbackIdentity : nil
        let automaticIdentity = isManualOverride ? nil : currentTrack.playbackIdentity
        let automaticGeneration = isManualOverride ? nil : automaticSwitchGeneration
        if let overrideIdentity {
            manuallyOverriddenTrackIdentity = overrideIdentity
        }
        sampleRateRequestRevision += 1
        requestedSampleRate = sampleRate
        requestedBitDepth = bitDepth
        queuedSampleRateRequest = SampleRateRequest(
            revision: sampleRateRequestRevision,
            sampleRate: sampleRate,
            bitDepth: bitDepth,
            device: device,
            manualOverrideIdentity: overrideIdentity,
            automaticTrackIdentity: automaticIdentity,
            automaticGeneration: automaticGeneration
        )
        processNextSampleRateRequest()
    }

    private func processNextSampleRateRequest() {
        guard !sampleRateWriteInFlight else {
            return
        }

        guard let request = nextValidSampleRateRequest() else {
            return
        }

        queuedSampleRateRequest = nil
        sampleRateWriteInFlight = true
        let audioService = audioService
        let musicService = musicService

        Task.detached(priority: .userInitiated) {
            let result: SampleRateWriteResult
            do {
                if let automaticTrackIdentity = request.automaticTrackIdentity,
                   let latestTrack = try? musicService.currentTrack(),
                   !Self.automaticRequest(
                       request,
                       matches: latestTrack,
                       identity: automaticTrackIdentity
                   ) {
                    result = .skipped(try? audioService.defaultOutputDevice())
                    await MainActor.run { [weak self] in
                        self?.finishSampleRateRequest(request, result: result)
                    }
                    return
                }

                try audioService.setOutputFormat(
                    sampleRate: request.sampleRate,
                    bitDepth: request.bitDepth,
                    forDevice: request.device
                )
                result = .success(try audioService.defaultOutputDevice())
            } catch {
                result = .failure(error.localizedDescription)
            }

            await MainActor.run { [weak self] in
                self?.finishSampleRateRequest(request, result: result)
            }
        }
    }

    private func finishSampleRateRequest(
        _ request: SampleRateRequest,
        result: SampleRateWriteResult
    ) {
        sampleRateWriteInFlight = false
        let isLatestRequest = request.revision == sampleRateRequestRevision
        let requestTarget = AutomaticOutputTarget(
            sampleRate: request.sampleRate,
            bitDepth: request.bitDepth
        )
        let staleAutomaticRequest = isStaleAutomaticRequest(request, target: requestTarget)

        if isLatestRequest {
            requestedSampleRate = nil
            requestedBitDepth = nil

            switch result {
            case .success(let refreshedDevice):
                if staleAutomaticRequest {
                    applyAutomaticSwitchIfNeeded(force: true, device: refreshedDevice)
                } else {
                    if defaultDevice != refreshedDevice {
                        defaultDevice = refreshedDevice
                    }
                    setLastMessage(
                        "已将 \(request.device.name) 切换到 "
                            + "\(formatDescription(sampleRate: request.sampleRate, bitDepth: request.bitDepth))。"
                    )
                    if queuedSampleRateRequest == nil {
                        refresh()
                    }
                }
            case .skipped(let refreshedDevice):
                applyAutomaticSwitchIfNeeded(device: refreshedDevice)
            case .failure(let message):
                if let overrideIdentity = request.manualOverrideIdentity,
                   manuallyOverriddenTrackIdentity == overrideIdentity {
                    manuallyOverriddenTrackIdentity = nil
                }
                if request.manualOverrideIdentity == nil,
                   lastAutomaticOutputTarget?.isEquivalent(to: requestTarget) == true {
                    lastAutomaticTrackIdentity = nil
                    lastAutomaticOutputTarget = nil
                }
                setLastMessage(message)
            }
        }

        processNextSampleRateRequest()
    }

    nonisolated private static func automaticRequest(
        _ request: SampleRateRequest,
        matches track: MusicTrack,
        identity: String
    ) -> Bool {
        guard track.playbackIdentity == identity,
              track.playbackState == .playing,
              let sampleRate = track.sampleRate,
              sampleRate >= 32_000.0,
              abs(sampleRate - request.sampleRate) < 1 else {
            return false
        }

        return true
    }

    private func nextValidSampleRateRequest() -> SampleRateRequest? {
        while let request = queuedSampleRateRequest {
            queuedSampleRateRequest = nil
            guard shouldDropBeforeWriting(request) else {
                return request
            }

            if request.revision == sampleRateRequestRevision {
                requestedSampleRate = nil
                requestedBitDepth = nil
            }
        }

        return nil
    }

    private func shouldDropBeforeWriting(_ request: SampleRateRequest) -> Bool {
        guard let automaticTrackIdentity = request.automaticTrackIdentity else {
            return false
        }

        if let automaticGeneration = request.automaticGeneration,
           automaticGeneration != automaticSwitchGeneration {
            return true
        }

        let requestTarget = AutomaticOutputTarget(
            sampleRate: request.sampleRate,
            bitDepth: request.bitDepth
        )
        guard currentTrack.playbackIdentity == automaticTrackIdentity,
              currentTrack.sampleRate.map(isValidAutomaticSampleRate) == true,
              currentTrack.sampleRate.map({ abs($0 - request.sampleRate) < 1 }) == true,
              lastAutomaticOutputTarget?.isEquivalent(to: requestTarget) == true else {
            return true
        }

        return false
    }

    private func isStaleAutomaticRequest(
        _ request: SampleRateRequest,
        target: AutomaticOutputTarget
    ) -> Bool {
        guard let automaticTrackIdentity = request.automaticTrackIdentity else {
            return false
        }

        if let automaticGeneration = request.automaticGeneration,
           automaticGeneration != automaticSwitchGeneration {
            return true
        }

        return automaticTrackIdentity != currentTrack.playbackIdentity
            || lastAutomaticOutputTarget.map { !$0.isEquivalent(to: target) } ?? true
    }

    func togglePlayback() {
        performMusicCommand { try $0.togglePlayPause() }
    }

    func nextTrack() {
        performMusicCommand(invalidatesAutomaticSwitches: true) { try $0.nextTrack() }
    }

    func previousTrack() {
        performMusicCommand(invalidatesAutomaticSwitches: true) { try $0.previousTrack() }
    }

    private func performMusicCommand(
        invalidatesAutomaticSwitches: Bool = false,
        _ command: @escaping @Sendable (any MusicNowPlayingServicing) throws -> Void
    ) {
        if invalidatesAutomaticSwitches {
            invalidateAutomaticRequestsForTrackChange()
        } else {
            cancelPendingAutomaticSwitch()
        }
        refreshRevision += 1
        let musicService = musicService

        Task.detached(priority: .userInitiated) {
            do {
                try command(musicService)
                try? await Task.sleep(for: .milliseconds(180))
                await MainActor.run { [weak self] in
                    self?.refresh()
                }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { [weak self] in
                    self?.setLastMessage(message)
                }
            }
        }
    }

    private func applyAutomaticSwitchIfNeeded(
        force: Bool = false,
        device observedDevice: AudioDevice? = nil
    ) {
        guard automaticSwitchingEnabled else {
            cancelPendingAutomaticSwitch()
            return
        }
        guard let sampleRate = currentTrack.sampleRate else {
            cancelPendingAutomaticSwitch()
            setLastMessage("Apple Music 没有提供这首曲目的采样率。")
            return
        }
        guard isValidAutomaticSampleRate(sampleRate) else {
            cancelPendingAutomaticSwitch()
            return
        }
        guard force || !switchOnlyWhilePlaying || currentTrack.playbackState == .playing else {
            cancelPendingAutomaticSwitch()
            return
        }
        guard let device = observedDevice ?? defaultDevice else {
            cancelPendingAutomaticSwitch()
            return
        }
        guard force || manuallyOverriddenTrackIdentity != currentTrack.playbackIdentity else {
            cancelPendingAutomaticSwitch()
            return
        }
        let bitDepth = preferredAutomaticBitDepth(for: device)
        let target = AutomaticOutputTarget(sampleRate: sampleRate, bitDepth: bitDepth)
        let trackIdentity = currentTrack.playbackIdentity
        let targetChanged = lastAutomaticOutputTarget.map { !$0.isEquivalent(to: target) } ?? true
        let trackChanged = lastAutomaticTrackIdentity != trackIdentity

        guard !target.matches(device) else {
            heldAutomaticDisplayTarget = target
            heldAutomaticDisplayTargetDate = Date()
            lastAutomaticTrackIdentity = trackIdentity
            lastAutomaticOutputTarget = target
            cancelPendingAutomaticSwitch()
            return
        }

        if !force, !trackChanged, !targetChanged {
            return
        }

        guard requestedSampleRate == nil
                || abs((requestedSampleRate ?? 0) - sampleRate) >= 1
                || requestedBitDepth != bitDepth else {
            return
        }

        if !force {
            scheduleAutomaticSwitch(trackIdentity: trackIdentity, target: target)
            return
        }

        cancelPendingAutomaticSwitch()
        issueAutomaticSwitch(trackIdentity: trackIdentity, target: target, device: device)
    }

    private func scheduleAutomaticSwitch(
        trackIdentity: String,
        target: AutomaticOutputTarget
    ) {
        if pendingAutomaticTrackIdentity == trackIdentity,
           pendingAutomaticOutputTarget?.isEquivalent(to: target) == true,
           pendingAutomaticGeneration == automaticSwitchGeneration {
            return
        }

        let generation = automaticSwitchGeneration
        cancelPendingAutomaticSwitch()
        pendingAutomaticTrackIdentity = trackIdentity
        pendingAutomaticOutputTarget = target
        pendingAutomaticGeneration = generation
        let musicService = musicService
        let audioService = audioService
        pendingAutomaticSwitchTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try await Task.sleep(for: Self.automaticSwitchConfirmationDelay)
            } catch {
                return
            }

            var latestTrack = try? musicService.currentTrack()
            if latestTrack?.sampleRate.map({ abs($0 - target.sampleRate) < 1 }) == true {
                do {
                    try await Task.sleep(for: Self.automaticSwitchSecondaryConfirmationDelay)
                    latestTrack = try? musicService.currentTrack()
                } catch {
                    return
                }
            }
            let latestDevice = try? audioService.defaultOutputDevice()
            guard !Task.isCancelled else {
                return
            }

            await MainActor.run { [weak self] in
                self?.confirmPendingAutomaticSwitch(
                    trackIdentity: trackIdentity,
                    target: target,
                    generation: generation,
                    latestTrack: latestTrack,
                    latestDevice: latestDevice
                )
            }
        }
    }

    private func confirmPendingAutomaticSwitch(
        trackIdentity: String,
        target: AutomaticOutputTarget,
        generation: Int,
        latestTrack: MusicTrack?,
        latestDevice: AudioDevice?
    ) {
        pendingAutomaticSwitchTask = nil
        pendingAutomaticTrackIdentity = nil
        pendingAutomaticOutputTarget = nil
        pendingAutomaticGeneration = nil

        if let latestTrack,
           currentTrack != latestTrack {
            updateCurrentTrack(latestTrack)
            loadArtworkIfNeeded(for: latestTrack)
        }

        guard automaticSwitchingEnabled,
              generation == automaticSwitchGeneration,
              currentTrack.playbackIdentity == trackIdentity,
              !switchOnlyWhilePlaying || currentTrack.playbackState == .playing,
              manuallyOverriddenTrackIdentity != trackIdentity,
              let sampleRate = currentTrack.sampleRate,
              isValidAutomaticSampleRate(sampleRate),
              let device = latestDevice ?? defaultDevice else {
            if let latestTrack,
               latestTrack.playbackIdentity != trackIdentity {
                applyAutomaticSwitchIfNeeded()
            }
            return
        }

        let confirmedTarget = AutomaticOutputTarget(
            sampleRate: sampleRate,
            bitDepth: preferredAutomaticBitDepth(for: device)
        )
        guard confirmedTarget.isEquivalent(to: target) else {
            if !confirmedTarget.matches(device) {
                issueAutomaticSwitch(
                    trackIdentity: currentTrack.playbackIdentity,
                    target: confirmedTarget,
                    device: device
                )
            }
            return
        }

        guard !target.matches(device) else {
            if defaultDevice != device {
                defaultDevice = device
            }
            lastAutomaticTrackIdentity = trackIdentity
            lastAutomaticOutputTarget = target
            return
        }

        guard !shouldDelayTransientAutomaticTarget(target, device: device) else {
            scheduleAutomaticSwitch(trackIdentity: trackIdentity, target: target)
            return
        }

        issueAutomaticSwitch(trackIdentity: trackIdentity, target: target, device: device)
    }

    private func issueAutomaticSwitch(
        trackIdentity: String,
        target: AutomaticOutputTarget,
        device: AudioDevice? = nil
    ) {
        lastAutomaticTrackIdentity = trackIdentity
        lastAutomaticOutputTarget = target
        applySampleRate(
            target.sampleRate,
            bitDepth: target.bitDepth,
            isManualOverride: false,
            device: device
        )
    }

    private func cancelPendingAutomaticSwitch() {
        pendingAutomaticSwitchTask?.cancel()
        pendingAutomaticSwitchTask = nil
        pendingAutomaticTrackIdentity = nil
        pendingAutomaticOutputTarget = nil
        pendingAutomaticGeneration = nil
    }

    private func isValidAutomaticSampleRate(_ sampleRate: Double) -> Bool {
        sampleRate >= Self.minimumAutomaticSampleRate
    }

    private func automaticDisplayTarget(for device: AudioDevice) -> AutomaticOutputTarget? {
        guard automaticSwitchingEnabled,
              !switchOnlyWhilePlaying || currentTrack.playbackState != .stopped,
              manuallyOverriddenTrackIdentity != currentTrack.playbackIdentity,
              let sampleRate = currentTrack.sampleRate,
              isValidAutomaticSampleRate(sampleRate),
              device.availableSampleRates.contains(where: { abs($0 - sampleRate) < 1 }) else {
            return heldAutomaticDisplayTarget(for: device)
        }

        let target = AutomaticOutputTarget(
            sampleRate: sampleRate,
            bitDepth: preferredAutomaticBitDepth(for: device)
        )
        if let stableTarget = stableAutomaticDisplayTarget(for: device, beforeShowing: target) {
            return stableTarget
        }

        return target
    }

    private func heldAutomaticDisplayTarget(for device: AudioDevice) -> AutomaticOutputTarget? {
        guard automaticSwitchingEnabled,
              let target = heldAutomaticDisplayTarget,
              let date = heldAutomaticDisplayTargetDate,
              Date().timeIntervalSince(date) < Self.automaticDisplayHoldWindow,
              device.availableSampleRates.contains(where: { abs($0 - target.sampleRate) < 1 }) else {
            return nil
        }

        return target
    }

    private func stableAutomaticDisplayTarget(
        for device: AudioDevice,
        beforeShowing target: AutomaticOutputTarget
    ) -> AutomaticOutputTarget? {
        guard let date = lastTrackIdentityChangeDate,
              Date().timeIntervalSince(date) < Self.transientTrackReversionWindow,
              !target.matches(device) else {
            return nil
        }

        let stableTarget = heldAutomaticDisplayTarget(for: device)
            ?? lastAutomaticOutputTarget
        guard let stableTarget,
              device.availableSampleRates.contains(where: { abs($0 - stableTarget.sampleRate) < 1 }),
              !stableTarget.isEquivalent(to: target) else {
            return nil
        }

        return stableTarget
    }

    private func shouldDelayTransientAutomaticTarget(
        _ target: AutomaticOutputTarget,
        device: AudioDevice
    ) -> Bool {
        guard let date = lastTrackIdentityChangeDate,
              Date().timeIntervalSince(date) < Self.transientTrackReversionWindow,
              !target.matches(device) else {
            return false
        }

        let stableTarget = heldAutomaticDisplayTarget(for: device)
            ?? lastAutomaticOutputTarget
        guard let stableTarget else {
            return false
        }

        return !stableTarget.isEquivalent(to: target)
    }

    private func preferredAutomaticBitDepth(for device: AudioDevice?) -> Int? {
        guard let device else {
            return nil
        }

        let available = device.availableBitDepths.sorted()
        if available.contains(24) {
            return 24
        }
        if let highestIntegerDepth = available.filter({ $0 < 32 }).max() {
            return highestIntegerDepth
        }
        return available.first
    }

    private func formatDescription(sampleRate: Double, bitDepth: Int?) -> String {
        if let bitDepth {
            return "\(SampleRateFormatter.string(sampleRate)) / \(bitDepth)-bit"
        }

        return SampleRateFormatter.string(sampleRate)
    }
}

private extension NSColor {
    func isVisuallyClose(to other: NSColor) -> Bool {
        guard let lhs = usingColorSpace(.deviceRGB),
              let rhs = other.usingColorSpace(.deviceRGB) else {
            return false
        }

        let distance = abs(lhs.redComponent - rhs.redComponent)
            + abs(lhs.greenComponent - rhs.greenComponent)
            + abs(lhs.blueComponent - rhs.blueComponent)
        return distance < 0.018
    }
}
