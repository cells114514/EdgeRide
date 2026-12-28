import Foundation

enum LocalRouter {
    // Only one graph search in memory at a time, including automatic reroutes.
    static let queue = DispatchQueue(label: "EdgeRide.route", qos: .userInitiated)
    static func options(_ graph:RoadGraph,_ start:XY,_ end:XY,heading:Double?,
                        preferBRouter:Bool,directory:URL? = Bundle.main.url(forResource:"BRouter",withExtension:nil))->[RideMode:RidePath]{
        if preferBRouter {
            if let route=plan(graph,start,end,heading:heading,directory:directory){return [.smart:route]}
            if let route=graph.plan(start,end,mode:.smart,heading:heading){return [.smart:route]}
        } else {
            let routes=graph.alternatives(start,end,heading:heading)
            if !routes.isEmpty{return routes}
            if let route=plan(graph,start,end,heading:heading,directory:directory){return [.smart:route]}
        }
        return [:]
    }

    static func plan(_ graph:RoadGraph, _ start:XY, _ end:XY, heading:Double?,
                     directory:URL? = Bundle.main.url(forResource:"BRouter",withExtension:nil)) -> RidePath? {
        guard let directory else {return nil}
        var buffer = [Double](repeating:0,count:16000)
        var length = 0.0
        let count = Int(edge_route(directory.path,
            graph.city.longitude(start),graph.city.latitude(start),
            graph.city.longitude(end),graph.city.latitude(end),
            heading ?? -1,&buffer,8000,&length))
        guard (2...8000).contains(count),length.isFinite,length>1,length<1_000_000 else{return nil}
        var points = [XY]()
        for i in 0..<count {
            let lat=buffer[i*2+1],lon=buffer[i*2]
            guard graph.city.contains(lat,lon) else{return nil}
            let p=graph.city.point(lat,lon)
            if p != points.last {points.append(p)}
        }
        guard points.count>1,let first=points.first,let last=points.last else{return nil}
        let a=Int(first.distance(start).rounded()), b=Int(last.distance(end).rounded())
        guard max(a,b)<=250 else{return nil}

        // The RD5 graph has no street names. Match directed geometry in either
        // direction against the existing OSM display layer, never filter by ride access.
        var near = Set<XY>()
        for p in points {
            for dx in -1...1 {for dy in -1...1 {near.insert(XY(p.x+dx,p.y+dy))}}
        }
        // BRouter may omit intermediate shape points on a straight section.
        // Require both ends on the same OSM way and check intervening geometry.
        var vertices = [XY:[(road:Int,index:Int)]]()
        for (id,road) in graph.ways.enumerated() {
            for (i,node) in road.nodes.enumerated() {
                let p=graph.points[node]
                if near.contains(p) {vertices[p,default:[]].append((id,i))}
            }
        }
        func matches(_ p:XY)->[(road:Int,index:Int)] {
            var result=[(Int,Int)]()
            for dx in -1...1 {for dy in -1...1 {
                if let hits=vertices[XY(p.x+dx,p.y+dy)] {result.append(contentsOf:hits)}
            }}
            return result
        }
        var names=[String](),lens=[Double]()
        for (p,q) in zip(points,points.dropFirst()) {
            var name="未命名道路", best=Double.infinity
            let ends=matches(q)
            let dx=Double(q.x-p.x),dy=Double(q.y-p.y),sq=dx*dx+dy*dy
            for a in matches(p) {
                let road=graph.ways[a.road]
                for b in ends where a.road==b.road && a.index != b.index {
                    let error=p.distance(graph.points[road.nodes[a.index]])+q.distance(graph.points[road.nodes[b.index]])
                    guard error<best else {continue}
                    let span=min(a.index,b.index)...max(a.index,b.index)
                    guard road.nodes[span].allSatisfy({ node in
                        let v=graph.points[node]
                        let x=Double(v.x-p.x),y=Double(v.y-p.y)
                        let t=min(1,max(0,(x*dx+y*dy)/sq))
                        return hypot(x-t*dx,y-t*dy)<=2.5
                    }) else {continue}
                    best=error
                    name=road.name.isEmpty ? (road.kind==4 ? "骑行道":"未命名道路"):road.name
                }
            }
            if names.last != name {names.append(name);lens.append(0)}
            lens[lens.count-1]+=p.distance(q)
        }
        // GZ2 uses cumulative distances on the integer display grid.
        var sum=0.0
        let lengths=lens.map{d -> Int in
            let prev=Int(sum.rounded());sum+=d;return Int(sum.rounded())-prev
        }
        return RidePath(points:points,streets:names,lengths:lengths,metres:Int(length.rounded()),
                        startGap:a,endGap:b,brouter:true)
    }
}
