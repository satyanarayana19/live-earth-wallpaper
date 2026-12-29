import Foundation
import simd

/// Positions of the sun and moon, from the standard formulas in Meeus, "Astronomical Algorithms".
struct Sky {
    var sunLat = 0.0, sunLon = 0.0       // point on Earth with the sun directly overhead (degrees)
    var moonLat = 0.0, moonLon = 0.0     // same for the moon
    var sunRA = 0.0, moonRA = 0.0
    var illuminated = 0.0                // lit fraction of the moon, 0...1
    var moonLight = SIMD3<Double>(0, 0, 1) // direction of sunlight on the moon: x right, y north, z to viewer

    static func wrap(_ d: Double) -> Double { d - 360 * floor((d + 180) / 360) }

    init(date: Date) {
        let r = Double.pi / 180
        let jd = date.timeIntervalSince1970 / 86400 + 2440587.5
        let T = (jd + 69.2 / 86400 - 2451545) / 36525   // dynamical time

        // Sun
        let L0 = 280.46646 + 36000.76983*T + 0.0003032*T*T
        let M = 357.52911 + 35999.05029*T - 0.0001537*T*T
        let C = (1.914602 - 0.004817*T)*sin(M*r) + (0.019993 - 0.000101*T)*sin(2*M*r) + 0.000289*sin(3*M*r)
        let om = 125.04 - 1934.136*T
        let dpsi = -0.00478*sin(om*r)
        let sunL = (L0 + C - 0.00569 + dpsi) * r
        let eps = (23.439291 - 0.0130042*T + 0.00256*cos(om*r)) * r
        let e = 0.016708634 - 0.000042037*T
        let sunDist = 149597870.7 * (1 - e*e) / (1 + e*cos((M + C)*r))
        let (sra, sdec) = Sky.equatorial(sunL, 0, eps)

        // Moon: main periodic terms
        let Lp = 218.3164477 + 481267.88123421*T - 0.0015786*T*T
        let D = 297.8501921 + 445267.1114034*T - 0.0018819*T*T
        let Mp = 134.9633964 + 477198.8675055*T + 0.0087414*T*T
        let F = 93.2720950 + 483202.0175233*T - 0.0036539*T*T
        let E = 1 - 0.002516*T
        let lon: [(Double, Double, Double, Double, Double, Double)] = [ // D M M' F, sin (lon), cos (dist)
            (0,0,1,0,6.288774,-20905.355),(2,0,-1,0,1.274027,-3699.111),(2,0,0,0,0.658314,-2955.968),
            (0,0,2,0,0.213618,-569.925),(0,1,0,0,-0.185116,48.888),(0,0,0,2,-0.114332,-3.149),
            (2,0,-2,0,0.058793,246.158),(2,-1,-1,0,0.057066,-152.138),(2,0,1,0,0.053322,-170.733),
            (2,-1,0,0,0.045758,-204.586),(0,1,-1,0,-0.040923,-129.620),(1,0,0,0,-0.034720,108.743),
            (0,1,1,0,-0.030383,104.755),(2,0,0,-2,0.015327,10.321),(0,0,1,2,-0.012528,0),
            (0,0,1,-2,0.010980,79.661),(4,0,-1,0,0.010675,-34.782),(0,0,3,0,0.010034,-23.210),
            (4,0,-2,0,0.008548,-21.636),(2,1,-1,0,-0.007888,24.208),(2,1,0,0,-0.006766,30.824),
            (1,0,-1,0,-0.005163,-8.379),(1,1,0,0,0.004987,-16.675),(2,-1,1,0,0.004036,-12.831)]
        let lat: [(Double, Double, Double, Double, Double)] = [
            (0,0,0,1,5.128122),(0,0,1,1,0.280602),(0,0,1,-1,0.277693),(2,0,0,-1,0.173237),
            (2,0,-1,1,0.055413),(2,0,-1,-1,0.046271),(2,0,0,1,0.032573),(0,0,2,1,0.017198),
            (2,0,1,-1,0.009266),(0,0,2,-1,0.008822),(2,-1,0,-1,0.008216),(2,0,-2,-1,0.004324),(2,0,1,1,0.004200)]
        var sl = 0.0, sr = 385000.56, sb = 0.0
        for t in lon {
            let arg = (t.0*D + t.1*M + t.2*Mp + t.3*F) * r, k = t.1 == 0 ? 1 : E
            sl += t.4*k*sin(arg); sr += t.5*k*cos(arg)
        }
        for t in lat { sb += t.4*(t.1 == 0 ? 1 : E)*sin((t.0*D + t.1*M + t.2*Mp + t.3*F) * r) }
        let (mra, mdec) = Sky.equatorial((Lp + sl + dpsi)*r, sb*r, eps)

        // Earth's rotation turns sky positions into places on the map
        let U = (jd - 2451545) / 36525
        let gmst = 280.46061837 + 360.98564736629*(jd - 2451545) + 0.000387933*U*U + dpsi*cos(eps)
        sunLat = sdec/r; sunLon = Sky.wrap(sra/r - gmst); sunRA = sra/r
        moonLat = mdec/r; moonLon = Sky.wrap(mra/r - gmst); moonRA = mra/r

        // Moon phase and the direction its lit side faces
        let cosPsi = sin(sdec)*sin(mdec) + cos(sdec)*cos(mdec)*cos(sra - mra)
        let i = atan2(sunDist*sqrt(max(0, 1 - cosPsi*cosPsi)), sr - sunDist*cosPsi)
        illuminated = (1 + cos(i)) / 2
        let chi = atan2(cos(sdec)*sin(sra - mra), sin(sdec)*cos(mdec) - cos(sdec)*sin(mdec)*cos(sra - mra))
        moonLight = SIMD3(-sin(chi)*sin(i), cos(chi)*sin(i), cos(i))  // east is left when north is up
    }

    static func equatorial(_ l: Double, _ b: Double, _ e: Double) -> (Double, Double) {
        var ra = atan2(sin(l)*cos(e) - tan(b)*sin(e), cos(l)); if ra < 0 { ra += 2 * .pi }
        return (ra, asin(sin(b)*cos(e) + cos(b)*sin(e)*sin(l)))
    }

    /// Height of the sun above the horizon at a place, in degrees.
    func sunAltitude(lat: Double, lon: Double) -> Double {
        let r = Double.pi / 180
        return asin(sin(lat*r)*sin(sunLat*r) + cos(lat*r)*cos(sunLat*r)*cos((lon - sunLon)*r)) / r
    }
}
