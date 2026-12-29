import AppKit
import Metal

/// Real aurora strength (NOAA) and satellite clouds (EUMETSAT). Requests carry no information about the user. Use from the main thread.
final class LiveSky {
    static let frames = 9, cw = 1024, ch = 512      // one picture every 3 hours, covering the last day
    private(set) var aurora: MTLTexture, clouds: MTLTexture
    private let device: MTLDevice, queue: MTLCommandQueue, session = URLSession(configuration: .ephemeral)
    private var pictures: [Int: [UInt8]] = [:], count = 0
    private var auroraTime = Date.distantPast, auroraTried = Date.distantPast, cloudsTried = Date.distantPast

    private(set) var orbit: StationOrbit?
    private var orbitTime = Date.distantPast, orbitTried = Date.distantPast

    /// The orbit is published daily and drifts slowly, so one that is a few days old is still accurate.
    var station: StationOrbit? { orbit.flatMap { abs(Date().timeIntervalSince($0.epoch)) < 5 * 86400 ? $0 : nil } }

    func refreshStation() {
        let now = Date()
        guard now.timeIntervalSince(orbitTime) > 12 * 3600, now.timeIntervalSince(orbitTried) > 3600 else { return }
        orbitTried = now
        get(URL(string: "https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=JSON")!) { data in
            guard let data, let o = StationOrbit(json: data) else { return }
            DispatchQueue.main.async { self.orbit = o; self.orbitTime = Date() }
        }
    }

    init(device: MTLDevice, queue: MTLCommandQueue) {
        self.device = device; self.queue = queue
        aurora = device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .r8Unorm, width: 360, height: 181, mipmapped: false))!
        clouds = LiveSky.cloudTexture(device)
    }
    private static func cloudTexture(_ d: MTLDevice) -> MTLTexture {
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: cw, height: ch, mipmapped: true)
        t.textureType = .type2DArray; t.arrayLength = frames
        return d.makeTexture(descriptor: t)!
    }

    // Old data is hidden rather than shown as if it were current
    var auroraReady: Bool { Date().timeIntervalSince(auroraTime) < 6 * 3600 }
    var cloudCount: Int { Date().timeIntervalSince1970 - Double(pictures.keys.max() ?? 0) < 12 * 3600 && count > 1 ? count : 0 }

    func refresh(aurora wantAurora: Bool, clouds wantClouds: Bool) {
        if wantAurora { refreshAurora() }
        if wantClouds { refreshClouds() }
    }

    private func get(_ url: URL, _ done: @escaping (Data?) -> Void) {
        session.dataTask(with: URLRequest(url: url, timeoutInterval: 45)) { d, r, _ in
            done((r as? HTTPURLResponse)?.statusCode == 200 ? d : nil)
        }.resume()
    }

    private func refreshAurora() {
        let now = Date()
        guard now.timeIntervalSince(auroraTime) > 2 * 3600, now.timeIntervalSince(auroraTried) > 600 else { return }
        auroraTried = now
        struct Reply: Decodable { let coordinates: [[Int]] }
        get(URL(string: "https://services.swpc.noaa.gov/json/ovation_aurora_latest.json")!) { data in
            guard let data, let list = try? JSONDecoder().decode(Reply.self, from: data).coordinates, list.count > 60000 else { return }
            var px = [UInt8](repeating: 0, count: 360 * 181)
            for p in list where p.count == 3 && (0..<360).contains(p[0]) && (-90...90).contains(p[1]) {
                px[(90 - p[1]) * 360 + (p[0] + 180) % 360] = UInt8(max(0, min(255, p[2])))
            }
            DispatchQueue.main.async {
                let t = self.device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .r8Unorm, width: 360, height: 181, mipmapped: false))!
                t.replace(region: MTLRegionMake2D(0, 0, 360, 181), mipmapLevel: 0, withBytes: px, bytesPerRow: 360)
                self.aurora = t; self.auroraTime = Date()
            }
        }
    }

    private func refreshClouds() {
        let now = Date(), step = 3 * 3600
        let latest = Int(now.timeIntervalSince1970 - 3600) / step * step      // each picture needs about an hour to be ready
        let wanted = (0..<LiveSky.frames).map { latest - (LiveSky.frames - 1 - $0) * step }, missing = wanted.filter { pictures[$0] == nil }
        guard !missing.isEmpty, now.timeIntervalSince(cloudsTried) > 600 else { return }
        cloudsTried = now
        let group = DispatchGroup(), iso = ISO8601DateFormatter()
        for time in missing {
            // The time must be given: without it the server returns a very old picture
            let url = URL(string: "https://view.eumetsat.int/geoserver/wms?SERVICE=WMS&REQUEST=GetMap&VERSION=1.3.0&LAYERS=mumi:worldcloudmap_ir108&STYLES=&CRS=EPSG:4326&BBOX=-90,-180,90,180&WIDTH=\(LiveSky.cw)&HEIGHT=\(LiveSky.ch)&FORMAT=image/jpeg&TIME=\(iso.string(from: Date(timeIntervalSince1970: Double(time))))")!
            group.enter()
            get(url) { data in
                var px: [UInt8]?
                if let data, let src = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
                   let c = CGContext(data: nil, width: LiveSky.cw, height: LiveSky.ch, bitsPerComponent: 8, bytesPerRow: LiveSky.cw, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) {
                    c.draw(image, in: CGRect(x: 0, y: 0, width: LiveSky.cw, height: LiveSky.ch))
                    px = Array(UnsafeRawBufferPointer(start: c.data!, count: LiveSky.cw * LiveSky.ch))
                }
                DispatchQueue.main.async { if let px { self.pictures[time] = px }; group.leave() }
            }
        }
        group.notify(queue: .main) {
            self.pictures = self.pictures.filter { wanted.contains($0.key) }
            let t = LiveSky.cloudTexture(self.device), ready = wanted.compactMap { self.pictures[$0] }
            guard ready.count > 1, let cb = self.queue.makeCommandBuffer(), let e = cb.makeBlitCommandEncoder() else { return }
            for (i, px) in ready.enumerated() {
                t.replace(region: MTLRegionMake2D(0, 0, LiveSky.cw, LiveSky.ch), mipmapLevel: 0, slice: i, withBytes: px, bytesPerRow: LiveSky.cw, bytesPerImage: 0)
            }
            e.generateMipmaps(for: t); e.endEncoding(); cb.commit()
            self.clouds = t; self.count = ready.count
        }
    }
}
