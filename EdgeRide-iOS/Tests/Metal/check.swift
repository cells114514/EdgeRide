import CoreGraphics
import Metal
import Foundation

@main struct Test {
    static func main() throws {
        let device=MTLCreateSystemDefaultDevice()!
        let source=try String(contentsOfFile:"EdgeRide/Roads.metal",encoding:.utf8)
        let library=try device.makeLibrary(source:source,options:nil)
        let texture=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:512,height:512,mipmapped:false)
        texture.usage = .renderTarget
        texture.storageMode = .shared
        let target=device.makeTexture(descriptor:texture)!
        let pass=MTLRenderPassDescriptor()
        let color=pass.colorAttachments[0]!
        color.texture=target;color.loadAction = .clear;color.storeAction = .store
        for city in RideCity.allCases where city.slot<=1 {
            let url=URL(fileURLWithPath:"EdgeRide/"+(city.folder.map{$0+"/"} ?? "")+"roads.json")
            let graph=try RoadGraph(url,city:city)
            let renderer=RoadRenderer(device:device,graph:graph,library:library)!
            let center=city.slot==0 ? XY(-23585,-26711):XY(8561,7202)
            var results=[Int]()
            for scale in [0.03,0.08,0.16,0.38,0.7,1.0,0.38] {
                let cmd=renderer.queue.makeCommandBuffer()!
                let encoder=cmd.makeRenderCommandEncoder(descriptor:pass)!
                renderer.encode(encoder,center:CGPoint(x:center.x,y:center.y),zoom:scale,size:CGSize(width:512,height:512),density:1)
                encoder.endEncoding()
                cmd.commit();cmd.waitUntilCompleted()
                precondition(cmd.status == .completed)
                var pixels=[UInt32](repeating:0,count:512*512)
                target.getBytes(&pixels,bytesPerRow:2048,from:MTLRegionMake2D(0,0,512,512),mipmapLevel:0)
                results.append(pixels.filter{($0 & 255)>0}.count)
            }
            print(city.id,results)
            precondition(results.min()!>0 && results[3]==results.last && Set(results).count>=5)
        }
    }
}
