import Foundation

/// Standard ELM327 AT initialization and OBD-II Mode 01/03 hex frame parser.
/// Designed for BLE 4.0+ adapters (Vgate iCar Pro BLE, vLinker, LELink).
public enum ELM327Protocol {
    public static let initializationCommands: [String] = [
        "ATZ",    // Reset adapter
        "ATE0",   // Echo off
        "ATL0",   // Linefeeds off
        "ATS0",   // Spaces off
        "ATH0",   // Headers off
        "ATSP0"   // Auto protocol detection
    ]

    public enum PIDCommand: String, CaseIterable, Sendable {
        case rpm = "010C"
        case speed = "010D"
        case coolantTemp = "0105"
        case throttle = "0111"
        case engineLoad = "0104"
        case batteryVoltage = "ATRV"
        case dtcCodes = "03"
    }

    /// Parses RPM response (`410CXXXX`). Formula: ((A * 256) + B) / 4.
    public static func parseRPM(_ raw: String) -> Double? {
        guard let bytes = extractMode01Bytes(raw, pidHex: "0C", expectedCount: 2) else { return nil }
        return Double(bytes[0] * 256 + bytes[1]) / 4.0
    }

    /// Parses vehicle speed (`410DXX`). Formula: A km/h.
    public static func parseSpeedKmh(_ raw: String) -> Double? {
        guard let bytes = extractMode01Bytes(raw, pidHex: "0D", expectedCount: 1) else { return nil }
        return Double(bytes[0])
    }

    /// Parses coolant temperature (`4105XX`). Formula: A - 40 (°C).
    public static func parseCoolantTempC(_ raw: String) -> Double? {
        guard let bytes = extractMode01Bytes(raw, pidHex: "05", expectedCount: 1) else { return nil }
        return Double(bytes[0]) - 40.0
    }

    /// Parses throttle position (`4111XX`). Formula: A * 100 / 255 (%).
    public static func parsePercent(_ raw: String, pidHex: String) -> Double? {
        guard let bytes = extractMode01Bytes(raw, pidHex: pidHex, expectedCount: 1) else { return nil }
        return (Double(bytes[0]) * 100.0) / 255.0
    }

    /// Parses `ATRV` voltage string (e.g. "12.6V" -> 12.6).
    public static func parseBatteryVoltage(_ raw: String) -> Double? {
        let cleaned = raw
            .replacingOccurrences(of: ">", with: "")
            .replacingOccurrences(of: "V", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(cleaned)
    }

    /// Parses Mode 03 DTC response (`43...`) into 5-character ISO 15031 codes (e.g. `P0301`).
    public static func parseDTCCodes(_ raw: String) -> [String] {
        let hex = normalizeHex(raw)
        guard !hex.contains("NODATA"), !hex.contains("ERROR") else { return [] }
        guard let startRange = hex.range(of: "43") else { return [] }
        let payload = String(hex[startRange.upperBound...])
        let chars = Array(payload)
        var codes: [String] = []
        var i = 0
        let prefixes = ["P", "C", "B", "U"]

        while i + 3 < chars.count {
            let pair1 = String(chars[i...(i + 1)])
            let pair2 = String(chars[(i + 2)...(i + 3)])
            i += 4
            guard let b1 = UInt8(pair1, radix: 16), let b2 = UInt8(pair2, radix: 16) else { continue }
            if b1 == 0 && b2 == 0 { continue }

            let systemIdx = Int((b1 & 0xC0) >> 6)
            let d1 = Int((b1 & 0x30) >> 4)
            let d2 = Int(b1 & 0x0F)
            let d3 = Int((b2 & 0xF0) >> 4)
            let d4 = Int(b2 & 0x0F)
            let code = String(format: "%@%X%X%X%X", prefixes[systemIdx], d1, d2, d3, d4)
            if !codes.contains(code) {
                codes.append(code)
            }
        }
        return codes
    }

    private static func extractMode01Bytes(_ raw: String, pidHex: String, expectedCount: Int) -> [Int]? {
        let hex = normalizeHex(raw)
        guard !hex.contains("NODATA"), !hex.contains("ERROR") else { return nil }
        let header = "41" + pidHex.uppercased()
        guard let range = hex.range(of: header) else { return nil }
        let rest = Array(hex[range.upperBound...])
        guard rest.count >= expectedCount * 2 else { return nil }

        var bytes: [Int] = []
        for idx in 0..<expectedCount {
            let s = String(rest[(idx * 2)..<(idx * 2 + 2)])
            guard let val = Int(s, radix: 16) else { return nil }
            bytes.append(val)
        }
        return bytes
    }

    private static func normalizeHex(_ raw: String) -> String {
        raw.uppercased().filter { $0.isLetter || $0.isNumber }
    }
}
