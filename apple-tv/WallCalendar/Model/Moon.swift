import Foundation

/// The moon's phase, from the mean new-moon formula in Meeus' "Astronomical
/// Algorithms" (chapter 49, largest terms). Within a few minutes, which is
/// plenty for a picture and a date.
struct Moon: Equatable {
    /// 0 is new, 0.5 is full, and it runs up to 1.
    var phase: Double
    var name: String
    var nextFull: Date

    /// k: a whole number is a new moon, plus a half is a full moon.
    static func moment(_ k: Double) -> Date {
        let t = k / 1236.85, r = Double.pi / 180
        let m = (2.5534 + 29.1053567 * k) * r
        let n = (201.5643 + 385.81693528 * k + 0.0107582 * t * t) * r
        let f = (160.7108 + 390.67050284 * k - 0.0016118 * t * t) * r
        let e = 1 - 0.002516 * t
        let c = k.truncatingRemainder(dividingBy: 1) == 0
            ? [-0.4072, 0.17241, 0.01608, 0.01039, 0.00739, -0.00514, 0.00208]
            : [-0.40614, 0.17302, 0.01614, 0.01043, 0.00734, -0.00515, 0.00209]
        var day = 2_451_550.09766 + 29.530588861 * k + 0.00015437 * t * t
        day += c[0] * sin(n) + c[1] * e * sin(m) + c[2] * sin(2 * n) + c[3] * sin(2 * f)
        day += c[4] * e * sin(n - m) + c[5] * e * sin(n + m) + c[6] * e * e * sin(2 * m)
        return Date(timeIntervalSince1970: (day - 2_440_587.5) * 86_400 - 69)
    }

    init(at now: Date) {
        var k = floor(now.timeIntervalSince(Moon.moment(0)) / (29.530588861 * 86_400))
        while Moon.moment(k + 1) <= now { k += 1 }
        while Moon.moment(k) > now { k -= 1 }
        let new = Moon.moment(k)
        phase = now.timeIntervalSince(new) / Moon.moment(k + 1).timeIntervalSince(new)
        let full = Moon.moment(k + 0.5)
        nextFull = full >= now || Day(full) == Day(now) ? full : Moon.moment(k + 1.5)
        let names: [(Double, String)] = [
            (0.034, "New moon"), (0.216, "Waxing crescent"), (0.284, "First quarter"), (0.466, "Waxing gibbous"),
            (0.534, "Full moon"), (0.716, "Waning gibbous"), (0.784, "Last quarter"), (0.966, "Waning crescent")]
        let p = phase
        name = names.first { p < $0.0 }?.1 ?? "New moon"
    }
}
