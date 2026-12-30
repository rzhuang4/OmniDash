import Foundation

/// Simplified NOAA solar elevation calculator to auto-switch day/twilight/night cockpit lighting.
public enum SolarCalculator {
    public static func solarElevationDeg(
        latitude: Double,
        longitude: Double,
        date: Date
    ) -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let dayOfYear = Double(calendar.ordinality(of: .day, in: .year, for: date) ?? 1)
        let hour = Double(comps.hour ?? 12)
        let minute = Double(comps.minute ?? 0)
        let second = Double(comps.second ?? 0)
        let utcHours = hour + minute / 60.0 + second / 3600.0

        // Fractional year in radians
        let gamma = (2.0 * .pi / 365.0) * (dayOfYear - 1.0 + (utcHours - 12.0) / 24.0)

        // Equation of time (minutes)
        let eqTime = 229.18 * (
            0.000075
            + 0.001868 * cos(gamma)
            - 0.032077 * sin(gamma)
            - 0.014615 * cos(2.0 * gamma)
            - 0.040849 * sin(2.0 * gamma)
        )

        // Solar declination (radians)
        let decl = 0.006918
            - 0.399912 * cos(gamma)
            + 0.070257 * sin(gamma)
            - 0.006758 * cos(2.0 * gamma)
            + 0.000907 * sin(2.0 * gamma)
            - 0.002697 * cos(3.0 * gamma)
            + 0.00148 * sin(3.0 * gamma)

        let timeOffset = eqTime + 4.0 * longitude
        let trueSolarTime = utcHours * 60.0 + timeOffset
        var hourAngleDeg = trueSolarTime / 4.0 - 180.0
        while hourAngleDeg < -180.0 { hourAngleDeg += 360.0 }
        while hourAngleDeg > 180.0 { hourAngleDeg -= 360.0 }

        let latRad = latitude * .pi / 180.0
        let haRad = hourAngleDeg * .pi / 180.0

        let sinElev = sin(latRad) * sin(decl) + cos(latRad) * cos(decl) * cos(haRad)
        let clampedSin = max(-1.0, min(1.0, sinElev))
        return asin(clampedSin) * 180.0 / .pi
    }

    public static func period(latitude: Double, longitude: Double, date: Date) -> SolarPeriod {
        let elev = solarElevationDeg(latitude: latitude, longitude: longitude, date: date)
        if elev >= 6.0 {
            return .day
        } else if elev >= -4.0 {
            return .twilight
        } else {
            return .night
        }
    }
}
