import Foundation

struct LocalLabel:Decodable {
    let name:String,x:Int,y:Int,rank:Int
    var point:XY {XY(x,y)}
}
extension RideCity {
    private final class Labels:NSObject {
        let rows:[LocalLabel]
        init(_ city:RideCity) {
#if os(iOS)
            let url=Bundle.main.url(forResource:"labels",withExtension:"json",subdirectory:"Regions/"+city.id)
#else
            let url:URL?=URL(fileURLWithPath:"EdgeRide/Regions/"+city.id+"/labels.json")
#endif
            rows=url.flatMap{try? Data(contentsOf:$0)}.flatMap{try? JSONDecoder().decode([LocalLabel].self,from:$0)} ?? []
        }
    }
    private static let labelCache=NSCache<NSString,Labels>()
    var labels:[LocalLabel] {
        let key=id as NSString
        if let box=Self.labelCache.object(forKey:key){return box.rows}
        let box=Labels(self)
        Self.labelCache.setObject(box,forKey:key)
        return box.rows
    }
}

// The grid is a lookup index only. A viewport is drawn in one continuous image.
final class MapIndex {
    struct Edge:Hashable {
        let a,b:Int32
        let kind:UInt8
    }
    struct Caption {
        let name:String,p:XY,priority:Int
        let street:Bool
    }
    struct Bucket {
        var roads=[Edge]()
        var captions=[Caption]()
    }
    let points:[XY]
    private var cells=[XY:Bucket]()
    private var overview=Bucket()
    private static func cell(_ p:XY)->XY {XY(p.x >> 10,p.y >> 10)}
    init(_ graph:RoadGraph) {
        points=graph.points
        func caption(_ c:Caption){
            cells[Self.cell(c.p),default:Bucket()].captions.append(c)
            if c.priority<=2 {overview.captions.append(c)}
        }
#if os(iOS)
        for s in graph.city.stops {caption(Caption(name:s.name,p:s.point,priority:1,street:false))}
#endif
        for s in graph.city.labels {caption(Caption(name:s.name,p:s.point,priority:s.rank,street:false))}
        for way in graph.ways where way.nodes.count>=2 {
            var best=0,anchor=XY(0,0)
            for (i,j) in zip(way.nodes,way.nodes.dropFirst()){
                let a=points[i],b=points[j],u=Self.cell(a),v=Self.cell(b)
                let edge=Edge(a:Int32(i),b:Int32(j),kind:UInt8(way.kind))
                if way.kind<=1 {overview.roads.append(edge)}
                for x in min(u.x,v.x)...max(u.x,v.x) {
                    for y in min(u.y,v.y)...max(u.y,v.y) {
                        cells[XY(x,y),default:Bucket()].roads.append(edge)
                    }
                }
                let length=abs(b.x-a.x)+abs(b.y-a.y)
                if length>best {best=length;anchor=XY((a.x+b.x)/2,(a.y+b.y)/2)}
            }
            if !way.name.isEmpty && way.name.count<=18 && best>5 {
                caption(Caption(name:way.name,p:anchor,priority:max(3,2+way.kind),street:true))
            }
        }
    }
    static func roadLevel(_ scale:Double)->Int {
        scale<0.008 ? 0:scale<0.025 ? 1:scale<0.065 ? 2:scale<0.14 ? 4:5
    }
    static func labelRank(_ scale:Double)->Int {
        scale<0.005 ? 0:scale<0.012 ? 1:scale<0.025 ? 2:scale<0.06 ? 3:scale<0.12 ? 4:scale<0.28 ? 5:scale<0.55 ? 6:7
    }
    func visible(_ center:XY,halfWidth:Int,halfHeight:Int,scale:Double,roads:Bool=true,labels:Bool=true)->Bucket {
        let west=center.x-halfWidth,east=center.x+halfWidth
        let south=center.y-halfHeight,north=center.y+halfHeight
        let maxKind=UInt8(Self.roadLevel(scale))
        let rank=Self.labelRank(scale)
        var result=Bucket(),crossings=Set<Edge>()
        func add(_ bucket:Bucket,unique:Bool){
            if roads {
                for e in bucket.roads where e.kind<=maxKind {
                    let a=points[Int(e.a)],b=points[Int(e.b)]
                    if min(a.x,b.x)>east || max(a.x,b.x)<west || min(a.y,b.y)>north || max(a.y,b.y)<south {continue}
                    if !unique && Self.cell(a) != Self.cell(b) && !crossings.insert(e).inserted {continue}
                    result.roads.append(e)
                }
            }
            guard labels else{return}
            for c in bucket.captions where c.priority<=rank && c.p.x>=west && c.p.x<=east && c.p.y>=south && c.p.y<=north {
                result.captions.append(c)
            }
        }
        if scale<0.025 {add(overview,unique:true)}
        else {
            for x in (west >> 10)...(east >> 10) {
                for y in (south >> 10)...(north >> 10) {
                    if let bucket=cells[XY(x,y)] {add(bucket,unique:false)}
                }
            }
        }
        result.captions.sort{$0.priority<$1.priority}
        return result
    }
}
