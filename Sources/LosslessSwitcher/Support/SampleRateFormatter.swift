import Foundation

enum SampleRateFormatter {
    static func string(_ value: Double?) -> String {
        guard let value else {
            return "未提供"
        }

        if value >= 1000 {
            let kilohertz = value / 1000
            if kilohertz.rounded() == kilohertz {
                return "\(Int(kilohertz)) kHz"
            }
            return String(format: "%.1f kHz", kilohertz)
        }

        return "\(Int(value)) Hz"
    }

    static func detailedString(_ value: Double?) -> String {
        guard let value else {
            return "未提供"
        }

        return "\(string(value)) (\(Int(value)) Hz)"
    }
}
