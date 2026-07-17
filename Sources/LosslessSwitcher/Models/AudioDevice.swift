import Foundation

struct AudioDevice: Identifiable, Hashable, Sendable {
    let id: UInt32
    let name: String
    let currentSampleRate: Double
    let availableSampleRates: [Double]
    let currentBitDepth: Int?
    let availableBitDepths: [Int]
    let usesFloatingPoint: Bool?

    var supportsSampleRateSwitching: Bool {
        availableSampleRates.count > 1
    }

    var transportFormatDescription: String {
        guard let currentBitDepth else {
            return "未知"
        }

        return "\(currentBitDepth)-bit"
    }

    var supportsBitDepthSwitching: Bool {
        availableBitDepths.count > 1
    }

    func updatingOutputFormat(sampleRate: Double, bitDepth: Int?) -> AudioDevice {
        AudioDevice(
            id: id,
            name: name,
            currentSampleRate: sampleRate,
            availableSampleRates: availableSampleRates,
            currentBitDepth: bitDepth ?? currentBitDepth,
            availableBitDepths: availableBitDepths,
            usesFloatingPoint: usesFloatingPoint
        )
    }
}
