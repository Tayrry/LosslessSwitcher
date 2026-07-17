import CoreAudio
import Foundation

enum AudioDeviceError: Error, LocalizedError {
    case noDefaultOutputDevice
    case propertyReadFailed(OSStatus)
    case propertyWriteFailed(OSStatus)
    case unsupportedSampleRate(Double)
    case unsupportedBitDepth(Int)

    var errorDescription: String? {
        switch self {
        case .noDefaultOutputDevice:
            "没有可用的默认输出设备。"
        case .propertyReadFailed(let status):
            "读取 CoreAudio 属性失败，状态码 \(status)。"
        case .propertyWriteFailed(let status):
            "写入 CoreAudio 属性失败，状态码 \(status)。"
        case .unsupportedSampleRate(let sampleRate):
            "当前输出设备不支持 \(SampleRateFormatter.string(sampleRate))。"
        case .unsupportedBitDepth(let bitDepth):
            "当前输出设备不支持 \(bitDepth)-bit。"
        }
    }
}

protocol AudioDeviceServicing: Sendable {
    func defaultOutputDevice() throws -> AudioDevice
    func setSampleRate(_ sampleRate: Double, forDeviceID deviceID: UInt32) throws
    func setOutputFormat(sampleRate: Double, bitDepth: Int?, forDeviceID deviceID: UInt32) throws
    func setOutputFormat(sampleRate: Double, bitDepth: Int?, forDevice device: AudioDevice) throws
    func setBitDepth(_ bitDepth: Int, forDeviceID deviceID: UInt32) throws
}

struct CoreAudioDeviceService: AudioDeviceServicing, Sendable {
    private static let physicalFormatsCache = PhysicalFormatsCache()

    func defaultOutputDevice() throws -> AudioDevice {
        let deviceID = try defaultOutputDeviceID()
        return try audioDevice(for: deviceID)
    }

    func setSampleRate(_ sampleRate: Double, forDeviceID deviceID: UInt32) throws {
        let device = try audioDevice(for: deviceID)
        guard device.availableSampleRates.contains(where: { abs($0 - sampleRate) < 1 }) else {
            throw AudioDeviceError.unsupportedSampleRate(sampleRate)
        }

        try setOutputFormat(
            sampleRate: sampleRate,
            bitDepth: device.currentBitDepth,
            forDeviceID: deviceID
        )
    }

    func setOutputFormat(
        sampleRate: Double,
        bitDepth: Int?,
        forDeviceID deviceID: UInt32
    ) throws {
        let device = try audioDevice(for: deviceID)
        try setOutputFormat(sampleRate: sampleRate, bitDepth: bitDepth, forDevice: device)
    }

    func setOutputFormat(
        sampleRate: Double,
        bitDepth: Int?,
        forDevice device: AudioDevice
    ) throws {
        guard device.availableSampleRates.contains(where: { abs($0 - sampleRate) < 1 }) else {
            throw AudioDeviceError.unsupportedSampleRate(sampleRate)
        }

        let currentFormat = try? currentPhysicalFormat(device.id)
        let availableBitDepths = availableBitDepths(
            device.id,
            sampleRate: sampleRate,
            currentFormat: currentFormat
        )
        let targetBitDepth = preferredBitDepth(
            requested: bitDepth,
            current: device.currentBitDepth,
            available: availableBitDepths
        )
        if formatAlreadyMatches(
            device,
            sampleRate: sampleRate,
            bitDepth: targetBitDepth
        ) {
            return
        }

        try updatePhysicalFormat(
            forDeviceID: device.id,
            sampleRate: sampleRate,
            bitDepth: targetBitDepth,
            requiresBitDepthMatch: targetBitDepth != nil
        )

        var target = Float64(sampleRate)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(
            AudioObjectID(device.id),
            &address,
            0,
            nil,
            UInt32(MemoryLayout<Float64>.size),
            &target
        )

        guard status == noErr else {
            throw AudioDeviceError.propertyWriteFailed(status)
        }
    }

    func setBitDepth(_ bitDepth: Int, forDeviceID deviceID: UInt32) throws {
        let device = try audioDevice(for: deviceID)
        guard device.availableBitDepths.contains(bitDepth) else {
            throw AudioDeviceError.unsupportedBitDepth(bitDepth)
        }

        try updatePhysicalFormat(
            forDeviceID: deviceID,
            sampleRate: device.currentSampleRate,
            bitDepth: bitDepth,
            requiresBitDepthMatch: true
        )
    }

    private func preferredBitDepth(
        requested: Int?,
        current: Int?,
        available: [Int]
    ) -> Int? {
        if let requested,
           available.contains(requested) {
            return requested
        }
        if let current,
           available.contains(current) {
            return current
        }

        return available.first
    }

    private func formatAlreadyMatches(
        _ device: AudioDevice,
        sampleRate: Double,
        bitDepth: Int?
    ) -> Bool {
        guard abs(device.currentSampleRate - sampleRate) < 1 else {
            return false
        }
        guard let bitDepth else {
            return true
        }
        return device.currentBitDepth == bitDepth
    }

    private func defaultOutputDeviceID() throws -> UInt32 {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )

        guard status == noErr else {
            throw AudioDeviceError.propertyReadFailed(status)
        }
        guard deviceID != kAudioObjectUnknown else {
            throw AudioDeviceError.noDefaultOutputDevice
        }

        return UInt32(deviceID)
    }

    private func audioDevice(for deviceID: UInt32) throws -> AudioDevice {
        let physicalFormat = try? currentPhysicalFormat(deviceID)
        let physicalFormats = try? availablePhysicalFormats(deviceID)
        let sampleRate = try currentSampleRate(deviceID)

        return AudioDevice(
            id: deviceID,
            name: try deviceName(deviceID),
            currentSampleRate: sampleRate,
            availableSampleRates: try availableSampleRates(deviceID),
            currentBitDepth: physicalFormat.map { Int($0.mBitsPerChannel) },
            availableBitDepths: availableBitDepths(
                deviceID,
                sampleRate: sampleRate,
                currentFormat: physicalFormat,
                physicalFormats: physicalFormats
            ),
            usesFloatingPoint: physicalFormat.map {
                ($0.mFormatFlags & AudioFormatFlags(kAudioFormatFlagIsFloat)) != 0
            }
        )
    }

    private func updatePhysicalFormat(
        forDeviceID deviceID: UInt32,
        sampleRate: Double,
        bitDepth: Int?,
        requiresBitDepthMatch: Bool
    ) throws {
        let streamID: AudioStreamID
        let currentFormat: AudioStreamBasicDescription
        do {
            guard let firstStream = try outputStreams(deviceID).first else {
                return
            }
            streamID = firstStream
            currentFormat = try currentPhysicalFormat(deviceID)
        } catch {
            if requiresBitDepthMatch {
                throw error
            }
            return
        }

        guard let candidate = bestPhysicalFormat(
            forDeviceID: deviceID,
            sampleRate: sampleRate,
            bitDepth: bitDepth,
            currentFormat: currentFormat,
            requiresBitDepthMatch: requiresBitDepthMatch
        ) else {
            if let bitDepth, requiresBitDepthMatch {
                throw AudioDeviceError.unsupportedBitDepth(bitDepth)
            }
            return
        }

        var targetFormat = candidate.mFormat
        targetFormat.mSampleRate = sampleRate
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyPhysicalFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(
            AudioObjectID(streamID),
            &address,
            0,
            nil,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &targetFormat
        )

        if status != noErr, requiresBitDepthMatch {
            throw AudioDeviceError.propertyWriteFailed(status)
        }
    }

    private func bestPhysicalFormat(
        forDeviceID deviceID: UInt32,
        sampleRate: Double,
        bitDepth: Int?,
        currentFormat: AudioStreamBasicDescription,
        requiresBitDepthMatch: Bool
    ) -> AudioStreamRangedDescription? {
        guard let formats = try? availablePhysicalFormats(deviceID) else {
            return nil
        }

        let currentBitDepth = Int(currentFormat.mBitsPerChannel)
        let desiredBitDepth = bitDepth ?? currentBitDepth
        let currentIsFloat = (currentFormat.mFormatFlags & AudioFormatFlags(kAudioFormatFlagIsFloat)) != 0
        let filtered = formats.filter { description in
            let format = description.mFormat
            guard format.mFormatID == currentFormat.mFormatID else {
                return false
            }
            guard sampleRateRange(description.mSampleRateRange, contains: sampleRate)
                    || abs(format.mSampleRate - sampleRate) < 1 else {
                return false
            }
            if requiresBitDepthMatch || desiredBitDepth > 0 {
                guard Int(format.mBitsPerChannel) == desiredBitDepth else {
                    return false
                }
            }
            if currentFormat.mChannelsPerFrame > 0,
               format.mChannelsPerFrame > 0,
               format.mChannelsPerFrame != currentFormat.mChannelsPerFrame {
                return false
            }
            let isFloat = (format.mFormatFlags & AudioFormatFlags(kAudioFormatFlagIsFloat)) != 0
            return isFloat == currentIsFloat || requiresBitDepthMatch
        }

        return filtered.sorted { lhs, rhs in
            let left = formatScore(lhs.mFormat, sampleRate: sampleRate, currentFormat: currentFormat)
            let right = formatScore(rhs.mFormat, sampleRate: sampleRate, currentFormat: currentFormat)
            return left < right
        }
        .first
    }

    private func availablePhysicalFormats(_ deviceID: UInt32) throws -> [AudioStreamRangedDescription] {
        if let cachedFormats = Self.physicalFormatsCache.formats(for: deviceID) {
            return cachedFormats
        }

        let streams = try outputStreams(deviceID)
        guard let streamID = streams.first else {
            return []
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyAvailablePhysicalFormats,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(
            AudioObjectID(streamID),
            &address,
            0,
            nil,
            &size
        )

        guard status == noErr else {
            throw AudioDeviceError.propertyReadFailed(status)
        }

        let count = Int(size) / MemoryLayout<AudioStreamRangedDescription>.stride
        var formats = Array(
            repeating: AudioStreamRangedDescription(
                mFormat: AudioStreamBasicDescription(),
                mSampleRateRange: AudioValueRange(mMinimum: 0, mMaximum: 0)
            ),
            count: count
        )
        status = AudioObjectGetPropertyData(
            AudioObjectID(streamID),
            &address,
            0,
            nil,
            &size,
            &formats
        )

        guard status == noErr else {
            throw AudioDeviceError.propertyReadFailed(status)
        }

        Self.physicalFormatsCache.insert(formats, for: deviceID)
        return formats
    }

    private func availableBitDepths(
        _ deviceID: UInt32,
        sampleRate: Double,
        currentFormat: AudioStreamBasicDescription?,
        physicalFormats: [AudioStreamRangedDescription]? = nil
    ) -> [Int] {
        let currentFormatID = currentFormat?.mFormatID
        let currentChannels = currentFormat?.mChannelsPerFrame ?? 0

        return (physicalFormats ?? (try? availablePhysicalFormats(deviceID)))?
            .filter { description in
                let format = description.mFormat
                guard sampleRateRange(description.mSampleRateRange, contains: sampleRate)
                        || abs(format.mSampleRate - sampleRate) < 1 else {
                    return false
                }
                if let currentFormatID, format.mFormatID != currentFormatID {
                    return false
                }
                if currentChannels > 0,
                   format.mChannelsPerFrame > 0,
                   format.mChannelsPerFrame != currentChannels {
                    return false
                }
                return true
            }
            .map { Int($0.mFormat.mBitsPerChannel) }
            .filter { $0 > 0 }
            .uniqued()
            .sorted() ?? []
    }

    private func sampleRateRange(_ range: AudioValueRange, contains sampleRate: Double) -> Bool {
        let minimum = min(range.mMinimum, range.mMaximum)
        let maximum = max(range.mMinimum, range.mMaximum)
        return sampleRate >= minimum - 1 && sampleRate <= maximum + 1
    }

    private func formatScore(
        _ format: AudioStreamBasicDescription,
        sampleRate: Double,
        currentFormat: AudioStreamBasicDescription
    ) -> Double {
        var score = abs(format.mSampleRate - sampleRate)
        if format.mBitsPerChannel != currentFormat.mBitsPerChannel {
            score += 1000
        }
        if format.mBytesPerFrame != currentFormat.mBytesPerFrame {
            score += 100
        }
        if format.mFormatFlags != currentFormat.mFormatFlags {
            score += 10
        }
        return score
    }

    private func currentPhysicalFormat(_ deviceID: UInt32) throws -> AudioStreamBasicDescription {
        let streams = try outputStreams(deviceID)
        guard let streamID = streams.first else {
            throw AudioDeviceError.propertyReadFailed(kAudioHardwareBadObjectError)
        }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyPhysicalFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(streamID),
            &address,
            0,
            nil,
            &size,
            &format
        )

        guard status == noErr else {
            throw AudioDeviceError.propertyReadFailed(status)
        }

        return format
    }

    private func outputStreams(_ deviceID: UInt32) throws -> [AudioStreamID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(
            AudioObjectID(deviceID),
            &address,
            0,
            nil,
            &size
        )

        guard status == noErr else {
            throw AudioDeviceError.propertyReadFailed(status)
        }

        let count = Int(size) / MemoryLayout<AudioStreamID>.stride
        var streams = Array(repeating: AudioStreamID(0), count: count)
        status = AudioObjectGetPropertyData(
            AudioObjectID(deviceID),
            &address,
            0,
            nil,
            &size,
            &streams
        )

        guard status == noErr else {
            throw AudioDeviceError.propertyReadFailed(status)
        }

        return streams
    }

    private func deviceName(_ deviceID: UInt32) throws -> String {
        var unmanagedName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(deviceID),
            &address,
            0,
            nil,
            &size,
            &unmanagedName
        )

        guard status == noErr else {
            throw AudioDeviceError.propertyReadFailed(status)
        }
        guard let unmanagedName else {
            throw AudioDeviceError.propertyReadFailed(kAudioHardwareUnspecifiedError)
        }

        return unmanagedName.takeUnretainedValue() as String
    }

    private func currentSampleRate(_ deviceID: UInt32) throws -> Double {
        var sampleRate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(deviceID),
            &address,
            0,
            nil,
            &size,
            &sampleRate
        )

        guard status == noErr else {
            throw AudioDeviceError.propertyReadFailed(status)
        }

        return sampleRate
    }

    private func availableSampleRates(_ deviceID: UInt32) throws -> [Double] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(
            AudioObjectID(deviceID),
            &address,
            0,
            nil,
            &size
        )

        guard status == noErr else {
            throw AudioDeviceError.propertyReadFailed(status)
        }

        let count = Int(size) / MemoryLayout<AudioValueRange>.stride
        var ranges = Array(
            repeating: AudioValueRange(mMinimum: 0, mMaximum: 0),
            count: count
        )
        status = AudioObjectGetPropertyData(
            AudioObjectID(deviceID),
            &address,
            0,
            nil,
            &size,
            &ranges
        )

        guard status == noErr else {
            throw AudioDeviceError.propertyReadFailed(status)
        }

        return ranges
            .flatMap { range -> [Double] in
                if abs(range.mMinimum - range.mMaximum) < 1 {
                    return [range.mMinimum]
                }
                return [range.mMinimum, range.mMaximum]
            }
            .filter { $0 > 0 }
            .map { Double($0) }
            .uniqued()
            .sorted()
    }
}

private final class PhysicalFormatsCache: @unchecked Sendable {
    private struct Entry {
        let formats: [AudioStreamRangedDescription]
        let date: Date
    }

    private let lock = NSLock()
    private var entries: [UInt32: Entry] = [:]
    private let timeToLive: TimeInterval = 8

    func formats(for deviceID: UInt32) -> [AudioStreamRangedDescription]? {
        lock.lock()
        defer { lock.unlock() }

        guard let entry = entries[deviceID],
              Date().timeIntervalSince(entry.date) < timeToLive else {
            entries.removeValue(forKey: deviceID)
            return nil
        }
        return entry.formats
    }

    func insert(_ formats: [AudioStreamRangedDescription], for deviceID: UInt32) {
        lock.lock()
        entries[deviceID] = Entry(formats: formats, date: Date())
        lock.unlock()
    }
}
