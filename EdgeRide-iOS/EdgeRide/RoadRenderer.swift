import CoreGraphics
import Foundation
import Metal

// Groups share a buffer. The CPU only tests their bounds, never rebuilds
// geometry or copies the road list on a gesture frame.
struct RoadMesh {
    struct Group {
        let kind:Int,bounds:CGRect,first:Int,count:Int
    }
    let vertices:[SIMD4<Float>]
    let groups:[Group]
    init(_ graph:RoadGraph) {
        var bins=[Int:[SIMD4<Float>]]()
        for way in graph.ways {
            for (i,j) in zip(way.nodes,way.nodes.dropFirst()) {
                let a=graph.points[i],b=graph.points[j]
                let cell=((a.x+65536)>>12)*128+((a.y+98304)>>12)
                bins[way.kind*16384+cell,default:[]].append(SIMD4(Float(a.x),Float(a.y),Float(b.x),Float(b.y)))
            }
        }
        var data=[SIMD4<Float>](),ranges=[Group]()
        data.reserveCapacity(bins.values.reduce(0){$0+$1.count})
        for key in bins.keys.sorted(by:>) {
            guard let batch=bins[key],!batch.isEmpty else{continue}
            var x=Float.infinity,y=x,r = -x,t = -x
            for e in batch {
                x=min(x,e.x,e.z);y=min(y,e.y,e.w)
                r=max(r,e.x,e.z);t=max(t,e.y,e.w)
            }
            let bounds=CGRect(x:CGFloat(x)-1,y:CGFloat(y)-1,width:CGFloat(r-x)+2,height:CGFloat(t-y)+2)
            ranges.append(Group(kind:key/16384,bounds:bounds,first:data.count,count:batch.count))
            data.append(contentsOf:batch)
        }
        vertices=data;groups=ranges
    }
}

final class RoadRenderer {
    private let pipeline:MTLRenderPipelineState
    let queue:MTLCommandQueue
    private let buffer:MTLBuffer
    private let groups:[RoadMesh.Group]
    private var routeBuffer:MTLBuffer?
    private var routeCount=0
    private static func upload(_ data:[SIMD4<Float>],_ device:MTLDevice)->MTLBuffer? {
        guard !data.isEmpty else{return nil}
        return data.withUnsafeBytes {device.makeBuffer(bytes:$0.baseAddress!,length:$0.count,options:.storageModeShared)}
    }
    init?(device:MTLDevice,graph:RoadGraph,library:MTLLibrary) {
        guard let queue=device.makeCommandQueue() else{return nil}
        let desc=MTLRenderPipelineDescriptor()
        desc.vertexFunction=library.makeFunction(name:"roadVertex")
        desc.fragmentFunction=library.makeFunction(name:"roadFragment")
        let color=desc.colorAttachments[0]!
        color.pixelFormat = .bgra8Unorm
        color.isBlendingEnabled=true
        color.sourceRGBBlendFactor = .sourceAlpha
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline=try? device.makeRenderPipelineState(descriptor:desc) else{return nil}
        let mesh=RoadMesh(graph)
        guard let buffer=Self.upload(mesh.vertices,device) else{return nil}
        self.queue=queue;self.pipeline=pipeline;self.buffer=buffer;groups=mesh.groups
    }
    func setRoute(_ route:[XY]) {
        let lines=zip(route,route.dropFirst()).map{a,b in SIMD4(Float(a.x),Float(a.y),Float(b.x),Float(b.y))}
        routeBuffer=Self.upload(lines,queue.device);routeCount=lines.count
    }
    func encode(_ enc:MTLRenderCommandEncoder,center:CGPoint,zoom:CGFloat,size:CGSize,density:CGFloat) {
        let scale=Float(zoom)
        let camera:[SIMD4<Float>]=[SIMD4(Float(center.x),Float(center.y),scale,Float(density)),
            SIMD4(2/Float(size.width),2/Float(size.height),0,0)]
        let w=(size.width/2+5)/zoom,h=(size.height/2+5)/zoom
        let rect=CGRect(x:center.x-w,y:center.y-h,width:w*2,height:h*2)
        let maxKind=MapIndex.roadLevel(Double(zoom))
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(camera,length:32,index:1)
        enc.setVertexBuffer(buffer,offset:0,index:0)
        func style(_ color:SIMD4<Float>,_ width:Float) {
            let values=[color,SIMD4(width,0,0,0)]
            enc.setVertexBytes(values,length:32,index:2)
        }
        var previous = -1
        for batch in groups where batch.kind<=maxKind && rect.intersects(batch.bounds) {
            let k=min(3,batch.kind)
            if k != previous {
                let value:Float=[0.63,0.55,0.41,0.27][k]
                let width:Float=[2.6,2.1,1.5,1.1][k]
                style(SIMD4(value,value,value,1),width*(scale<0.04 ? 0.57:1))
                previous=k
            }
            enc.drawPrimitives(type:.triangle,vertexStart:batch.first*6,vertexCount:batch.count*6)
        }
        if let routeBuffer {
            enc.setVertexBuffer(routeBuffer,offset:0,index:0)
            style(SIMD4(1,1,1,1),8)
            enc.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:routeCount*6)
            style(SIMD4(0.04,0.52,1,1),5)
            enc.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:routeCount*6)
        }
    }
}
