// Draw a small, pixel-independent macOS utility icon at each Finder size.
import Foundation
import CoreGraphics
import ImageIO

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let codes = ["icp4","ic11","icp5","ic12","ic07","ic13","ic08","ic14","ic09","ic10"]
var blocks = Data()
var next = 0
func block(_ type: String, _ payload: Data) -> Data {
    let size = withUnsafeBytes(of: UInt32(payload.count + 8).bigEndian) { Data($0) }
    return Data(type.utf8) + size + payload
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func tint(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 255)/255, CGFloat((hex >> 8) & 255)/255,
                                           CGFloat(hex & 255)/255, alpha])!
}
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = pt * scale
        let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: CGFloat(px)/1024, y: CGFloat(px)/1024)
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
            CGPath(roundedRect: CGRect(x:x, y:y, width:w, height:h), cornerWidth:r, cornerHeight:r, transform:nil)
        }
        func paint(_ path: CGPath, _ color: CGColor) {
            ctx.setFillColor(color)
            ctx.addPath(path)
            ctx.fillPath()
        }
        let back = rect(100,100,824,824,190)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width:0, height:-18), blur:32, color:tint(0x0a1c37, 0.27))
        paint(back, tint(0x237fdd))
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(back)
        ctx.clip()
        let colors = [tint(0x3cc6d7), tint(0x226cda), tint(0x263490)]
        let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations:[0,0.55,1])!
        ctx.drawLinearGradient(gradient, start:CGPoint(x:380,y:930), end:CGPoint(x:650,y:100), options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        ctx.restoreGState()
        func line(_ points: [(Int,Int)], _ width: CGFloat, _ color: CGColor) {
            ctx.beginPath()
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setLineWidth(width)
            ctx.setStrokeColor(color)
            ctx.addLines(between: points.map { CGPoint(x:$0.0, y:$0.1) })
            ctx.strokePath()
        }
        let white = tint(0xffffff)
        for y in [740,287] {
            line([(282,y+33),(316,y),(282,y-33)],32,white)
            paint(rect(393, CGFloat(y)-22, 316,44,22),tint(0xffffff,0.90))
        }
        ctx.saveGState()
        ctx.setShadow(offset:CGSize(width:0,height:-9),blur:18,color:tint(0x122576,0.26))
        paint(rect(208,386,608,250,58),white)
        ctx.restoreGState()
        line([(265,546),(303,508),(341,546)],32,tint(0x1b63c6))
        paint(rect(396,513,336,45,22),tint(0x205acd))
        paint(rect(396,443,228,32,16),tint(0x77c7ee))
        let png = NSMutableData()
        let target = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1,nil)!
        CGImageDestinationAddImage(target, ctx.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(target))
        blocks += block(codes[next], png as Data)
        next += 1
    }
}
try block("icns", blocks).write(to: output)
