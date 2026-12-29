import AppKit
import Metal
import MetalKit
import simd

struct Uniforms { var sunMoon = SIMD4<Float>(), moonLight = SIMD4<Float>(), size = SIMD4<Float>(), mouse = SIMD4<Float>(), fx = SIMD4<Float>(), fx2 = SIMD4<Float>(), station = SIMD4<Float>() }

struct Effects { var stars = true, glow = true, mouse = true, labels = true, midnight = true, temps = true, comets = true, aurora = true, clouds = true, station = true }

let cities: [(name: String, lat: Double, lon: Double, zone: String)] = [
    ("Los Angeles", 34.05, -118.24, "America/Los_Angeles"), ("New York", 40.71, -74.01, "America/New_York"),
    ("São Paulo", -23.55, -46.63, "America/Sao_Paulo"), ("London", 51.51, -0.13, "Europe/London"),
    ("Cairo", 30.04, 31.24, "Africa/Cairo"), ("Dubai", 25.20, 55.27, "Asia/Dubai"),
    ("New Delhi", 28.61, 77.21, "Asia/Kolkata"), ("Singapore", 1.35, 103.82, "Asia/Singapore"),
    ("Tokyo", 35.68, 139.69, "Asia/Tokyo"), ("Sydney", -33.87, 151.21, "Australia/Sydney")]

/// Indian cities share New Delhi's time, so they show only a name, to the left or right of the dot.
let indianCities: [(name: String, lat: Double, lon: Double, left: Bool)] = [
    ("Visakhapatnam", 17.69, 83.22, false)]

/// Things every screen can share.
final class Shared {
    let device: MTLDevice, queue: MTLCommandQueue, basePipe: MTLRenderPipelineState, framePipe: MTLRenderPipelineState
    let relief: MTLTexture, lights: MTLTexture, moon: MTLTexture, station: MTLTexture, borders: Data, live: LiveSky

    init(resources: URL) throws {
        let device = MTLCreateSystemDefaultDevice()!
        self.device = device; queue = device.makeCommandQueue()!
        live = LiveSky(device: device, queue: queue)
        let lib = try device.makeLibrary(source: shaderSource, options: nil)
        func pipe(_ f: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: "vmain"); d.fragmentFunction = lib.makeFunction(name: f)
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try d.makePipeline(device)
        }
        basePipe = try pipe("baseMap"); framePipe = try pipe("frameMain")
        let l = MTKTextureLoader(device: device)
        let o: [MTKTextureLoader.Option: Any] = [.SRGB: false, .generateMipmaps: true, .textureStorageMode: MTLStorageMode.private.rawValue]
        relief = try l.newTexture(URL: resources.appendingPathComponent("relief.jpg"), options: o)
        lights = try l.newTexture(URL: resources.appendingPathComponent("lights.jpg"), options: o)
        moon = try l.newTexture(URL: resources.appendingPathComponent("moon.jpg"), options: o)
        station = try l.newTexture(URL: resources.appendingPathComponent("station.png"), options: o)
        borders = try Data(contentsOf: resources.appendingPathComponent("borders.bin"))
    }
}
extension MTLRenderPipelineDescriptor {
    func makePipeline(_ d: MTLDevice) throws -> MTLRenderPipelineState { try d.makeRenderPipelineState(descriptor: self) }
}

final class Renderer {
    let s: Shared, w: Int, h: Int, scale: CGFloat
    private let land: MTLTexture, lines: MTLTexture, labels: MTLTexture, base: MTLTexture
    private var labelMinute = -1, baseTime = -1e9, shown = [Bool](), shownWeather = 0, sky = Sky(date: Date())

    init(shared: Shared, width: Int, height: Int, scale: CGFloat) {
        s = shared; w = width; h = height; self.scale = scale
        func tex(_ f: MTLPixelFormat, _ target: Bool = false) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: width, height: height, mipmapped: false)
            d.usage = target ? [.renderTarget, .shaderRead] : .shaderRead
            if target { d.storageMode = .private }
            return shared.device.makeTexture(descriptor: d)!
        }
        land = tex(.r8Unorm); lines = tex(.r8Unorm); labels = tex(.bgra8Unorm); base = tex(.bgra8Unorm, true)
        drawBorders()
    }

    private func point(_ lat: Double, _ lon: Double) -> CGPoint {
        CGPoint(x: (lon + 180) / 360 * Double(w), y: (lat + 90) / 180 * Double(h))
    }
    private func upload(_ c: CGContext, _ t: MTLTexture) {
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: c.data!, bytesPerRow: c.bytesPerRow)
    }

    private func drawBorders() {
        func gray() -> CGContext {
            let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            c.setFillColor(gray: 1, alpha: 1); c.setStrokeColor(gray: 1, alpha: 1); return c
        }
        let fill = gray(), stroke = gray()
        stroke.setLineWidth(0.55 * scale); stroke.setLineJoin(.round)
        s.borders.withUnsafeBytes { b in
            var o = 0
            func u32() -> Int { defer { o += 4 }; return Int(b.loadUnaligned(fromByteOffset: o, as: UInt32.self)) }
            var poly = CGMutablePath()
            func flush() { if !poly.isEmpty { fill.addPath(poly); fill.fillPath(using: .evenOdd) }; poly = CGMutablePath() }
            for _ in 0..<u32() {
                let n = u32(); if u32() == 1 { flush() }
                var pen = false, prevEdge = false
                for i in 0..<n {
                    let x = Double(b.loadUnaligned(fromByteOffset: o, as: Int16.self)) / 180
                    let y = Double(b.loadUnaligned(fromByteOffset: o + 2, as: Int16.self)) / 360; o += 4
                    let p = point(y, x), edge = abs(x) > 179.97 || y < -89.9
                    if i == 0 { poly.move(to: p) } else { poly.addLine(to: p) }
                    // Skip the artificial seam where the flat map is cut
                    if pen && !(edge && prevEdge) { stroke.addLine(to: p) } else { stroke.move(to: p) }
                    pen = true; prevEdge = edge
                }
                poly.closeSubpath(); stroke.strokePath()   // one outline at a time; a single huge path is very slow
            }
            flush()
        }
        upload(fill, land); upload(stroke, lines)
    }

    private func drawLabels(_ date: Date, _ fx: Effects) {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "h:mm a · EEE"
        let shadow = NSShadow(); shadow.shadowColor = NSColor(white: 0, alpha: 0.85); shadow.shadowBlurRadius = 3.5 * scale
        if fx.midnight { drawMidnight(c, date, shadow) }
        if fx.station, let orbit = s.live.station { drawTrail(c, orbit, date) }
        func dot(_ lat: Double, _ lon: Double, _ size: CGFloat) -> CGPoint {
            let p = point(lat, lon), day = sky.sunAltitude(lat: lat, lon: lon) > -0.833, r = size * scale
            c.saveGState()
            c.setShadow(offset: .zero, blur: 6 * scale, color: (day ? NSColor(red: 1, green: 0.8, blue: 0.3, alpha: 1) : NSColor(red: 0.4, green: 0.65, blue: 1, alpha: 1)).cgColor)
            c.setFillColor((day ? NSColor(red: 1, green: 0.86, blue: 0.42, alpha: 1) : NSColor(red: 0.72, green: 0.86, blue: 1, alpha: 1)).cgColor)
            c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2*r, height: 2*r))
            c.restoreGState()
            return p
        }
        for city in indianCities where fx.labels {
            let p = dot(city.lat, city.lon, 2.1)
            let a = NSAttributedString(string: city.name + (fx.temps ? Weather.shared.label(city.name) : ""), attributes: [.font: NSFont.systemFont(ofSize: 8.5 * scale, weight: .semibold),
                .foregroundColor: NSColor(white: 1, alpha: 0.95), .shadow: shadow]), z = a.size()
            a.draw(at: CGPoint(x: city.left ? p.x - z.width - 4.5 * scale : p.x + 4.5 * scale, y: p.y - z.height / 2))
        }
        for city in cities where fx.labels {
            f.timeZone = TimeZone(identifier: city.zone)
            let p = dot(city.lat, city.lon, 3.2)
            func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat, _ dy: CGFloat) {
                let a = NSAttributedString(string: s, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size * scale, weight: weight),
                    .foregroundColor: NSColor(white: 1, alpha: alpha), .shadow: shadow])
                a.draw(at: CGPoint(x: p.x - a.size().width / 2, y: p.y - dy * scale))
            }
            text(city.name + (fx.temps ? Weather.shared.label(city.name) : ""), 11, .semibold, 1, 19)
            text(f.string(from: date), 9.5, .medium, 0.88, 31)
        }
        c.flush(); upload(c, labels)
    }

    /// Where the Space Station has been during the last 40 minutes, fading out.
    private func drawTrail(_ c: CGContext, _ orbit: StationOrbit, _ date: Date) {
        c.saveGState(); c.setLineWidth(1.3 * scale); c.setLineCap(.butt)
        var last = orbit.below(date)
        for k in 1...80 {
            let p = orbit.below(date.addingTimeInterval(Double(k) * -30))
            if abs(p.lon - last.lon) < 180 {     // skip the jump at the map edge
                c.setStrokeColor(NSColor(red: 0.62, green: 0.86, blue: 1, alpha: 0.7 * pow(1 - CGFloat(k) / 81, 1.4)).cgColor)
                c.move(to: point(last.lat, last.lon)); c.addLine(to: point(p.lat, p.lon)); c.strokePath()
            }
            last = p
        }
        c.restoreGState()
    }

    /// The meridian where it is 12:00 AM now. The new date begins on its east (right) side.
    private func drawMidnight(_ c: CGContext, _ date: Date, _ shadow: NSShadow) {
        let hours = (date.timeIntervalSince1970 / 3600).truncatingRemainder(dividingBy: 24)
        let lon = Sky.wrap(-hours * 15), f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "EEE d MMM"
        let local = date.addingTimeInterval(lon / 15 * 3600)
        let before = f.string(from: local.addingTimeInterval(-60)), after = f.string(from: local.addingTimeInterval(60))
        let tint = NSColor(red: 0.78, green: 0.72, blue: 1, alpha: 1), y = point(-59, 0).y, k = scale
        func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size * k, weight: weight), .foregroundColor: NSColor.white, .shadow: shadow])
        }
        // Drawn three times so it stays whole while crossing the edge of the map
        for shift in [-w, 0, w] {
            let x = point(0, lon).x + CGFloat(shift)
            let title = text("12:00 AM", 11, .semibold), ts = title.size()
            let pill = CGRect(x: x - ts.width/2 - 9*k, y: y - ts.height/2 - 3*k, width: ts.width + 18*k, height: ts.height + 6*k)
            c.saveGState()
            c.setShadow(offset: .zero, blur: 7*k, color: tint.cgColor)
            c.setStrokeColor(tint.withAlphaComponent(0.85).cgColor); c.setLineWidth(1.2*k); c.setLineDash(phase: 0, lengths: [7*k, 5*k])
            c.move(to: CGPoint(x: x, y: 0)); c.addLine(to: CGPoint(x: x, y: pill.minY))
            c.move(to: CGPoint(x: x, y: pill.maxY)); c.addLine(to: CGPoint(x: x, y: CGFloat(h))); c.strokePath()
            c.restoreGState()
            c.addPath(CGPath(roundedRect: pill, cornerWidth: pill.height/2, cornerHeight: pill.height/2, transform: nil))
            c.setFillColor(NSColor(red: 0.16, green: 0.12, blue: 0.36, alpha: 0.88).cgColor); c.fillPath()
            title.draw(at: CGPoint(x: x - ts.width/2, y: y - ts.height/2))
            let a = text("‹ " + before, 10, .medium), b = text(after + " ›", 10, .medium)
            // The map edge is the date line, so a date must never spill past it
            let ax = pill.minX - 8*k - a.size().width, bx = pill.maxX + 8*k
            if shift == 0 && ax >= 0 { a.draw(at: CGPoint(x: ax, y: y - a.size().height/2)) }
            if shift == 0 && bx + b.size().width <= CGFloat(w) { b.draw(at: CGPoint(x: bx, y: y - b.size().height/2)) }
        }
    }

    func encode(to target: MTLTexture, in cmd: MTLCommandBuffer, date: Date, time: Double, mouse: SIMD3<Float>, fx: Effects) {
        let now = date.timeIntervalSince1970, minute = Int(floor(now / 60))
        let orbit = fx.station ? s.live.station : nil
        let want = [fx.labels, fx.midnight, fx.temps, orbit != nil], weather = Weather.shared.version
        let relabel = minute != labelMinute || want != shown || weather != shownWeather
        let stale = abs(now - baseTime) >= 15 || relabel
        if stale { sky = Sky(date: date) }
        if relabel { drawLabels(date, fx); labelMinute = minute; shown = want; shownWeather = weather }
        let r = Float.pi / 180
        var u = Uniforms()
        u.sunMoon = SIMD4(Float(sky.sunLat)*r, Float(sky.sunLon)*r, Float(sky.moonLat)*r, Float(sky.moonLon)*r)
        u.moonLight = SIMD4(Float(sky.moonLight.x), Float(sky.moonLight.y), Float(sky.moonLight.z), 0)
        u.size = SIMD4(Float(w), Float(h), Float(scale), Float(time))
        u.mouse = SIMD4(mouse.x, mouse.y, fx.mouse ? mouse.z : 0, 0)
        u.fx = SIMD4(fx.stars ? 1 : 0, fx.glow ? 1 : 0, 1, fx.comets ? 1 : 0)
        let cloudCount = s.live.cloudCount
        u.fx2 = SIMD4(fx.aurora && s.live.auroraReady ? 1 : 0, fx.clouds && cloudCount > 1 ? 1 : 0, 0, Float(cloudCount))
        if let p = orbit?.below(date) { u.station = SIMD4(Float(p.lon / 360 + 0.5), Float(0.5 - p.lat / 180), 1, 0) }
        func pass(_ t: MTLTexture, _ p: MTLRenderPipelineState, _ tex: [MTLTexture]) {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = t; d.colorAttachments[0].loadAction = .dontCare; d.colorAttachments[0].storeAction = .store
            let e = cmd.makeRenderCommandEncoder(descriptor: d)!
            e.setRenderPipelineState(p); e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
            for (i, x) in tex.enumerated() { e.setFragmentTexture(x, index: i) }
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
        }
        if stale {
            pass(base, s.basePipe, [s.relief, s.lights, s.moon, land, lines, labels])
            baseTime = now
        }
        pass(target, s.framePipe, [base, labels, s.live.aurora, s.live.clouds, s.station])
    }

    /// Draws one picture to a PNG, used for previews and checks.
    func savePNG(_ url: URL, date: Date, time: Double, mouse: SIMD3<Float>, fx: Effects) {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget]; d.storageMode = .shared
        let t = s.device.makeTexture(descriptor: d)!, cmd = s.queue.makeCommandBuffer()!
        encode(to: t, in: cmd, date: date, time: time, mouse: mouse, fx: fx); cmd.commit(); cmd.waitUntilCompleted()
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        t.getBytes(c.data!, bytesPerRow: w*4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let o = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(o, c.makeImage()!, nil); CGImageDestinationFinalize(o)
    }
}
