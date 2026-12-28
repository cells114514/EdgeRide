import Foundation

struct RideCity:Hashable,Identifiable {
    let id:String,rawValue:String
    let lon,lat,sx,sy,west,south,east,north:Double
    let slot:Int
    var folder:String? {slot==0 ? nil:"Regions/"+id}
    static func parse(_ csv:String)->[RideCity] {
        var result=[RideCity]()
        for row in csv.split(whereSeparator:{$0.isNewline}) where !row.hasPrefix("#") {
            let f=row.split(separator:",",omittingEmptySubsequences:false).map(String.init)
            guard f.count==11,(1...24).contains(f[0].utf8.count),
                  f[0].allSatisfy({"abcdefghijklmnopqrstuvwxyz0123456789_-".contains($0)}),
                  (1...18).contains(f[1].utf8.count),let code=Int(f[10]),(0...127).contains(code),
                  !result.contains(where:{$0.id==f[0] || $0.slot==code}) else{continue}
            let v=f[2...9].compactMap{Double($0)}
            guard v.count==8,v.allSatisfy({$0.isFinite}) else{continue}
            let c=RideCity(id:f[0],rawValue:f[1],lon:v[0],lat:v[1],sx:v[2],sy:v[3],
                           west:v[4],south:v[5],east:v[6],north:v[7],slot:code)
            guard c.west >= -180,c.east<=180,c.south >= -90,c.north<=90,c.west<c.east,c.south<c.north,
                  c.contains(c.lat,c.lon),(1000...120000).contains(c.sx),(100000...120000).contains(c.sy),
                  (c.lon-c.west)*c.sx<=65536,(c.east-c.lon)*c.sx<65536,
                  (c.lat-c.south)*c.sy<=98304,(c.north-c.lat)*c.sy<98304 else{continue}
            result.append(c)
            if result.count==32 {break}
        }
        return result
    }
    static let allCases:[RideCity] = {
#if os(iOS)
        guard let url=Bundle.main.url(forResource:"cities",withExtension:"csv") else{return []}
#else
        let url=URL(fileURLWithPath:"../MultiCity/maps/cities.csv")
#endif
        return parse((try? String(contentsOf:url,encoding:.utf8)) ?? "")
    }()
    static let initial=allCases.first ?? RideCity(id:"",rawValue:"无离线地区",lon:0,lat:0,sx:1,sy:1,west:0,south:0,east:0,north:0,slot:-1)
    static func region(_ slot:Int)->RideCity? {allCases.first{$0.slot==slot}}
    func contains(_ y:Double,_ x:Double)->Bool {x>=west && x<=east && y>=south && y<=north}
    static func locate(_ y:Double,_ x:Double)->RideCity? {allCases.first{$0.contains(y,x)}}
    func point(_ y:Double,_ x:Double)->XY {
        XY(Int(((x-lon)*sx).rounded()),Int(((y-lat)*sy).rounded()))
    }
    func latitude(_ p:XY)->Double {lat+Double(p.y)/sy}
    func longitude(_ p:XY)->Double {lon+Double(p.x)/sx}
}

struct XY: Codable, Hashable {
    let x:Int, y:Int
    init(_ x:Int,_ y:Int){self.x=x;self.y=y}
    func distance(_ p:XY)->Double { hypot(Double(x-p.x),Double(y-p.y)) }
    static func gps(_ lat:Double,_ lon:Double)->XY {
        RideCity.initial.point(lat,lon)
    }
}
struct Road: Decodable {
    let name:String, kind:Int, dir:Int, id:Int, nodes:[Int]
    init(from decoder:Decoder)throws {
        var a=try decoder.unkeyedContainer()
        name=try a.decode(String.self);kind=try a.decode(Int.self)
        dir=try a.decode(Int.self);id=try a.decode(Int.self);nodes=try a.decode([Int].self)
    }
}
enum RideMode:String,CaseIterable {
    case smart="智能推荐",bike="骑行友好",short="距离最短"
    var weights:[Double] {
        switch self {
        case .smart:return [1,1.2,1.08,1,0.87,1.15]
        case .bike:return [1,1.45,1.15,1,0.77,1.22]
        case .short:return [1,1,1,1,1,1]
        }
    }
}
struct RidePath: Codable {
    var points:[XY], streets:[String], lengths:[Int], metres:Int, startGap:Int, endGap:Int
    var brouter:Bool? = nil
}
private struct Link {let to:Int, way:Int, length:Double}
private struct State:Hashable {let node:Int, way:Int}
private struct Heap {
    typealias Item=(score:Double,cost:Double,state:State)
    var data=[Item]()
    mutating func push(_ a:Item) {
        var i=data.count;data.append(a)
        while i>0 && data[(i-1)/2].score>a.score {data[i]=data[(i-1)/2];i=(i-1)/2}
        data[i]=a
    }
    mutating func pop()->Item? {
        guard let first=data.first else{return nil}
        let tail=data.removeLast()
        if data.isEmpty{return first}
        var i=0
        while 2*i+1<data.count {
            var j=2*i+1
            if j+1<data.count && data[j+1].score<data[j].score {j+=1}
            if data[j].score>=tail.score {break}
            data[i]=data[j];i=j
        }
        data[i]=tail;return first
    }
}
final class RoadGraph {
    let points:[XY], ways:[Road]
    private var links:[[Link]], turns=[Int:[[Int]]]()
    let city:RideCity
    init(_ url:URL,city:RideCity = .initial)throws {
        self.city=city
        struct File:Decodable {let points:[[Int]],ways:[Road],blocked:[Int],turns:[[Int]]}
        let file=try JSONDecoder().decode(File.self,from:Data(contentsOf:url))
        points=file.points.map{XY($0[0],$0[1])};ways=file.ways
        links=Array(repeating:[],count:points.count)
        let blocked=Set(file.blocked)
        for t in file.turns {turns[t[0],default:[]].append(t)}
        for (w,r) in ways.enumerated() where r.dir != 0 {
            for (a,b) in zip(r.nodes,r.nodes.dropFirst()) where !blocked.contains(a) && !blocked.contains(b) {
                let m=max(0.01,points[a].distance(points[b]))
                if r.dir != -1 {links[a].append(Link(to:b,way:w,length:m))}
                if r.dir != 1 {links[b].append(Link(to:a,way:w,length:m))}
            }
        }
    }
    private struct Snap {
        let a:Int,b:Int,way:Int,p:XY,gap:Double,fraction:Double
    }
    private func snap(_ p:XY)->[Snap] {
        var hits=[Snap]()
        for a in points.indices where !links[a].isEmpty {
            let u=points[a]
            for edge in links[a] {
                let v=points[edge.to]
                if p.x<min(u.x,v.x)-350 || p.x>max(u.x,v.x)+350 ||
                   p.y<min(u.y,v.y)-350 || p.y>max(u.y,v.y)+350 {continue}
                let dx=v.x-u.x,dy=v.y-u.y
                let f=max(0,min(1,Double((p.x-u.x)*dx+(p.y-u.y)*dy)/Double(max(1,dx*dx+dy*dy))))
                let point=XY(u.x+Int((f*Double(dx)).rounded()),u.y+Int((f*Double(dy)).rounded()))
                let gap=point.distance(p)
                if gap<=350 {hits.append(Snap(a:a,b:edge.to,way:edge.way,p:point,gap:gap,fraction:f))}
            }
        }
        return Array(hits.sorted{$0.gap<$1.gap}.prefix(192))
    }
    func route(_ start:XY,_ end:XY,friendly:Bool=true)->RidePath? {
        plan(start,end,mode:friendly ? .bike:.short)
    }
    func plan(_ start:XY,_ end:XY,mode:RideMode,heading:Double?=nil)->RidePath? {
        solve(snap(start),snap(end),end,mode,heading)
    }
    func alternatives(_ start:XY,_ end:XY,heading:Double?=nil)->[RideMode:RidePath] {
        let a=snap(start),b=snap(end)
        var result=[RideMode:RidePath]()
        for mode in RideMode.allCases {result[mode]=solve(a,b,end,mode,heading)}
        return result
    }
    private func solve(_ starts:[Snap],_ ends:[Snap],_ end:XY,_ mode:RideMode,_ heading:Double?)->RidePath? {
        guard !starts.isEmpty,!ends.isEmpty else{return nil}
        let weights=mode.weights
        // Split only directed edges in this query. A projection cannot connect parallel roads.
        var virtual=[XY](),extra=[Int:[Link]](),sources=[(Int,Double)](),goals=[Int:Double]()
        func node(_ s:Snap)->Int {
            if s.p==points[s.a] {return s.a}
            if s.p==points[s.b] {return s.b}
            virtual.append(s.p);return points.count+virtual.count-1
        }
        func point(_ i:Int)->XY {i<points.count ? points[i]:virtual[i-points.count]}
        func add(_ a:Int,_ b:Int,_ w:Int){
            extra[a,default:[]].append(Link(to:b,way:w,length:point(a).distance(point(b))))
        }
        let targets=ends.map(node)
        for (e,i) in zip(ends,targets) {
            goals[i]=e.gap
            if i>=points.count {add(e.a,i,e.way)}
        }
        for s in starts {
            let i=node(s)
            sources.append((i,s.gap))
            if i<points.count {continue}
            add(i,s.b,s.way)
            for (e,j) in zip(ends,targets) where j>=points.count && s.a==e.a && s.b==e.b && s.way==e.way && s.fraction<e.fraction {
                add(i,j,s.way)
            }
        }
        var queue=Heap(), dist=[State:Double](), prev=[State:State]()
        var best=Double.infinity, goal:State?
        for (i,gap) in sources {
            let s=State(node:i,way:-1)
            if dist[s] != nil {continue}
            dist[s]=gap*30;queue.push((gap*30,gap*30,s))
        }
        while let item=queue.pop(){
            if item.score>=best {break}
            let u=item.state
            if item.cost != dist[u] {continue}
            if let gap=goals[u.node],item.cost+gap*30<best && u.way>=0 {
                goal=u;best=item.cost+gap*30
            }
            var outgoing=u.node<points.count ? links[u.node] : []
            if let additions=extra[u.node] {outgoing+=additions}
            for l in outgoing {
                if u.way>=0,let rules=turns[u.node],rules.contains(where:{
                    $0[1]==ways[u.way].id && (($0[2]==ways[l.way].id) != ($0[3]==1))
                }) {continue}
                let v=State(node:l.to,way:l.way)
                var d=item.cost+l.length*weights[ways[l.way].kind]
                if mode != .short {
                    if u.way<0,let h=heading,h>=0,l.length>=3 {
                        let a=point(u.node),b=point(l.to)
                        let angle=atan2(Double(b.x-a.x),Double(b.y-a.y))
                        d+=45*(1-cos(angle-h*Double.pi/180))
                    }
                    if u.way>=0 && u.way != l.way && ways[u.way].name != ways[l.way].name {
                        d+=mode == .smart ? 12:4
                    }
                }
                if d >= dist[v,default:.infinity] {continue}
                dist[v]=d;prev[v]=u
                queue.push((d+0.77*point(v.node).distance(end),d,v))
            }
        }
        guard var v=goal else{return nil}
        var path=[v]
        while let u=prev[v]{path.append(u);v=u}
        path.reverse()
        let pts=path.map{point($0.node)}
        let startGap=Int(((dist[path[0]] ?? 0)/30).rounded())
        var names=[String](),lens=[Double](),total=0.0
        for i in 1..<pts.count {
            let road=ways[path[i].way], m=pts[i-1].distance(pts[i])
            let name=road.name.isEmpty ? (road.kind==4 ? "骑行道":"未命名道路") : road.name
            if name != names.last {names.append(name);lens.append(0)}
            lens[lens.count-1]+=m;total+=m
        }
        guard total>1 else{return nil}
        return RidePath(points:pts,streets:names,lengths:lens.map{Int($0.rounded())},metres:Int(total.rounded()),startGap:startGap,endGap:Int(pts.last!.distance(end).rounded()))
    }
}

// GZ1 local metre grid. The same payload can be imported by SD or Bluetooth.
extension RoadGraph {
    func package(_ ride:RidePath,names:Bool=true,reroute:Bool=false) -> Data? {
        guard (2...8000).contains(ride.points.count) else {return nil}
        var body=Data()
        func put(_ v:Int){body.append(UInt8(truncatingIfNeeded:v));body.append(UInt8(truncatingIfNeeded:v>>8))}
        func point(_ p:XY){put((p.x+65537)/2);put((p.y+98305)/3)}
        put(ride.points.count)
        for p in ride.points {point(p)}
        func cell(_ p:XY)->Int {((p.x+65536)/250)*1000+(p.y+98304)/250}
        var nearby=Set<Int>()
        for (a,b) in zip(ride.points,ride.points.dropFirst()) {
            let steps=1+Int(a.distance(b)/120)
            for j in 0...steps {
                let k=cell(XY(a.x+(b.x-a.x)*j/steps,a.y+(b.y-a.y)*j/steps))
                for dx in -1...1 {for dy in -1...1 {nearby.insert(k+dx*1000+dy)}}
            }
        }
        var lines=[(Int,XY,XY)]()
        for r in ways {
            for (i,j) in zip(r.nodes,r.nodes.dropFirst()) {
                let a=points[i], b=points[j]
                if nearby.contains(cell(a)) || nearby.contains(cell(b)) {lines.append((r.kind,a,b))}
            }
        }
        lines.sort{$0.0<$1.0}
        // GZ2 footer: update flag, cumulative start metres + UTF-8 names, byte length.
        var footer=Data()
        if names {
            footer.append(UInt8((city.slot << 1) + (reroute ? 1:0)))
            var metres=0
            for (name,length) in zip(ride.streets,ride.lengths) {
                var label=String(name.prefix(8))
                while label.utf8.count>24 {label.removeLast()}
                if footer.count+5+label.utf8.count>60000 {return nil}
                for i in 0..<4 {footer.append(UInt8(truncatingIfNeeded:metres>>(8*i)))}
                footer.append(UInt8(label.utf8.count))
                footer.append(contentsOf:label.utf8)
                metres+=length
            }
        }
        let capacity=(250000-14-body.count-footer.count)/9
        for (kind,a,b) in lines.prefix(min(24000,capacity)){
            body.append(UInt8(kind));point(a);point(b)
        }
        if names {body.append(footer);put(footer.count)}
        var hash:UInt32=2166136261
        for byte in body {hash=(hash ^ UInt32(byte)) &* 16777619}
        guard names || city.slot == 0 else{return nil}
        var file=Data((city.slot>1 ? "MC2!" : city.slot==1 ? "ZH2!" : names ? "GZ2!":"GZ1!").utf8)
        for n in [UInt32(body.count),hash] {
            for i in 0..<4 {file.append(UInt8(truncatingIfNeeded:n>>(i*8)))}
        }
        file.append(body)
        return file
    }
}

extension RidePath {
    var detour:Bool {
        guard let a=points.first,let b=points.last else{return true}
        return Double(metres)>max(2000,2*a.distance(b))
    }
    func separation(from p:XY)->Double {
        var nearest=Double.infinity
        for (a,b) in zip(points,points.dropFirst()) {
            let dx=b.x-a.x,dy=b.y-a.y
            let t=max(0,min(1,Double((p.x-a.x)*dx+(p.y-a.y)*dy)/Double(max(1,dx*dx+dy*dy))))
            nearest=min(nearest,hypot(Double(p.x-a.x)-t*Double(dx),Double(p.y-a.y)-t*Double(dy)))
        }
        return nearest
    }
}

struct Deviation {
    private var previous:TimeInterval?
    private var count=0
    mutating func confirm(distance:Double,accuracy:Double,time:TimeInterval)->Bool {
        guard accuracy>=0,accuracy<=50,distance>max(40,2*accuracy) else{
            count=0;previous=nil;return false
        }
        if let last=previous {
            if time<=last {return false}
            if time-last>15 {count=0}
        }
        previous=time;count+=1
        if count<3 {return false}
        count=0;return true
    }
}

// The preview retains its background. Only omit it on a matching local map.
enum MapTransfer {
    static func region(_ packet:Data)->RideCity? {
        guard packet.count>=31 else{return nil}
        let n=Int(packet[packet.count-2])+256*Int(packet[packet.count-1])
        guard n>=7,n<=packet.count-24 else{return nil}
        let slot=Int(packet[packet.count-2-n]>>1)
        guard packet.prefix(4)==Data((slot==0 ? "GZ2!":slot==1 ? "ZH2!":"MC2!").utf8) else{return nil}
        return RideCity.region(slot)
    }
    static func compact(_ packet:Data)->Data {
        guard region(packet) != nil else{return packet}
        let first=14+4*(Int(packet[12])+256*Int(packet[13]))
        let tail=2+Int(packet[packet.count-2])+256*Int(packet[packet.count-1])
        guard first+tail<packet.count,(packet.count-first-tail)%9==0 else{return packet}
        var wire=Data(packet.prefix(first))
        wire.append(packet.suffix(tail))
        var h:UInt32=2166136261
        for b in wire.dropFirst(12){h=(h ^ UInt32(b)) &* 16777619}
        let size=wire.count-12
        for i in 0..<4 {
            wire[4+i]=UInt8(truncatingIfNeeded:size>>(i*8))
            wire[8+i]=UInt8(truncatingIfNeeded:h>>(i*8))
        }
        return wire
    }
}

// The route determines the zoom. Include the extra area on the wider axis
// so the phone can draw every visible road independently of the BLE packet.
struct RouteViewport: Hashable {
    let center: XY
    let scale: CGFloat
    let radius: Int

    init(points:[XY],size:CGSize) {
        let xs=points.map { $0.x }, ys=points.map { $0.y }
        let x=xs.min() ?? 0, y=ys.min() ?? 0
        let dx=(xs.max() ?? x)-x, dy=(ys.max() ?? y)-y
        center=XY(x+dx/2,y+dy/2)
        scale=min(max(1,size.width-42)/CGFloat(max(1,dx)),
                  max(1,size.height-42)/CGFloat(max(1,dy)))
        radius=Int(ceil(max(size.width,size.height)/(2*scale)))+2
    }
}
