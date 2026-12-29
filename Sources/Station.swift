import Foundation

/// The Space Station's published orbit, moved forward to any moment.
struct StationOrbit {
    let epoch: Date, n, ndot, e, i, node, peri, anomaly: Double      // radians, seconds

    init?(json: Data) {
        guard let o = (try? JSONSerialization.jsonObject(with: json) as? [[String: Any]])?.first else { return nil }
        func d(_ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        guard let text = o["EPOCH"] as? String, let whole = f.date(from: String(text.prefix(19))), let n = d("MEAN_MOTION"), let nd = d("MEAN_MOTION_DOT"),
              let e = d("ECCENTRICITY"), let i = d("INCLINATION"), let node = d("RA_OF_ASC_NODE"), let peri = d("ARG_OF_PERICENTER"), let m = d("MEAN_ANOMALY") else { return nil }
        let r = Double.pi / 180
        epoch = whole.addingTimeInterval(Double("0" + text.dropFirst(19)) ?? 0)
        self.n = n * 2 * .pi / 86400; ndot = nd * 2 * .pi / (86400 * 86400)
        self.e = e; self.i = i*r; self.node = node*r; self.peri = peri*r; anomaly = m*r
    }

    /// The point on Earth directly below the station, in degrees.
    func below(_ date: Date) -> (lat: Double, lon: Double) {
        let t = date.timeIntervalSince(epoch), a = pow(398600.4418 / (n*n), 1/3.0), p = a * (1 - e*e)
        let k = 1.5 * 1.08262668e-3 * pow(6378.137 / p, 2) * n            // slow turning of the orbit caused by Earth's bulge
        let M = anomaly + n*t + ndot*t*t, w = peri + k * (2 - 2.5 * sin(i)*sin(i)) * t, O = node - k * cos(i) * t
        var E = M; for _ in 0..<6 { E -= (E - e*sin(E) - M) / (1 - e*cos(E)) }
        let u = w + 2 * atan2(sqrt(1+e) * sin(E/2), sqrt(1-e) * cos(E/2))
        let days = date.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545
        let spin = (280.46061837 + 360.98564736629 * days).truncatingRemainder(dividingBy: 360) * .pi / 180
        let lat = asin(sin(i) * sin(u)), lon = atan2(cos(i) * sin(u), cos(u)) + O - spin
        return (atan(tan(lat) / 0.99330562) * 180 / .pi, atan2(sin(lon), cos(lon)) * 180 / .pi)
    }
}
