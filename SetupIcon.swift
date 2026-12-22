// Draw the setup utility's own icon locally. No browser artwork is bundled.
import AppKit
let destination = URL(fileURLWithPath:CommandLine.arguments[1])
let types = [["icp4","icp5","ic07","ic08","ic09"],["ic11","ic12","ic13","ic14","ic10"]]
var chunks = Data()
func chunk(_ type: String, _ content: Data) -> Data {
    var size = UInt32(content.count+8).bigEndian
    return Data(type.utf8) + Data(bytes:&size,count:4) + content
}
func paint(_ rect:NSRect,_ radius:CGFloat,_ color:NSColor) {
    color.setFill()
    NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).fill()
}
for scale in [1,2] {
    for (index,n) in [16,32,128,256,512].enumerated() {
        let size = n*scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let ctx = NSGraphicsContext(bitmapImageRep:bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=ctx
        ctx.cgContext.scaleBy(x:CGFloat(size)/1024,y:CGFloat(size)/1024)
        let panel=NSBezierPath(roundedRect:NSRect(x:92,y:92,width:840,height:840),xRadius:192,yRadius:192)
        let shadow=NSShadow();shadow.shadowColor=NSColor.black.withAlphaComponent(0.21);shadow.shadowBlurRadius=26;shadow.shadowOffset=NSSize(width:0,height:-14)
        NSGraphicsContext.saveGraphicsState()
        shadow.set();NSColor.white.setFill();panel.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors:[NSColor(srgbRed:0.99,green:0.70,blue:0.73,alpha:1),NSColor(srgbRed:0.73,green:0.65,blue:1,alpha:1),NSColor(srgbRed:0.46,green:0.50,blue:0.98,alpha:1)])!.draw(in:panel,angle:115)
        paint(NSRect(x:392,y:157,width:474,height:710),125,.white)
        for (i,len) in [152,109,136].enumerated(){
            paint(NSRect(x:175,y:CGFloat(595-84*i),width:CGFloat(len),height:34),17,NSColor.white.withAlphaComponent(i==0 ? 1:0.7))
        }
        for i in 0..<3 {
            paint(NSRect(x:174+57*i,y:746,width:35,height:35),17.5,.white)
        }
        NSGraphicsContext.restoreGraphicsState()
        let png=bitmap.representation(using:.png,properties:[:])!
        chunks.append(chunk(types[scale-1][index],png))
    }
}
try chunk("icns",chunks).write(to:destination)
