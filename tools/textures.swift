// Converts the NASA images into small greyscale textures.
import Foundation
import CoreGraphics
import ImageIO
let a = CommandLine.arguments
let W = 5400, H = 2700
func load(_ p: String) -> CGImage {
    CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil)!, 0, nil)!
}
func save(_ g: [UInt8], _ p: String) {
    var g = g
    let c = CGContext(data: &g, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: p) as CFURL, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
    precondition(CGImageDestinationFinalize(d))
}
func rgba(_ p: String) -> [UInt8] {
    var b = [UInt8](repeating: 0, count: W*H*4)
    let c = CGContext(data: &b, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W*4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.interpolationQuality = .high
    c.draw(load(p), in: CGRect(x: 0, y: 0, width: W, height: H))
    return b
}
let day = rgba(a[1]), night = rgba(a[2])
var dg = [UInt8](repeating: 0, count: W*H), ng = dg
for i in 0..<W*H {
    let r = Double(day[i*4]), g = Double(day[i*4+1]), b = Double(day[i*4+2])
    dg[i] = UInt8(min(255, 0.35*r + 0.5*g + 0.15*b))
    // City lights are warm; moonlit ground and ice in the image are blue. Keep what is warm and bright.
    let nr = Double(night[i*4]), nb = Double(night[i*4+2])
    ng[i] = UInt8(max(0, min(255, (nr - 0.55*nb - 14) * 1.9)))
}
save(dg, a[3] + "/relief.jpg"); save(ng, a[3] + "/lights.jpg")
