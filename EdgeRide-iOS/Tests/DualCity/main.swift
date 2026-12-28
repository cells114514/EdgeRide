import Foundation

func verify(_ input:String,_ name:String,_ city:RideCity){
    guard case .point(let p)=MapPlace.parse(input),p.city==city,p.name==name else{fatalError("unexpected destination: "+input)}
    guard case .point(let q)=MapPlace.parse(p.link),q==p else{fatalError("lost favorite")}
}
verify("分享地点 https://maps.apple.com/place?coordinate=22.265,113.583&name=珠海渔女","珠海渔女",RideCity.region(1)!)
verify("https://maps.apple.com/?q=%E5%B9%BF%E5%B7%9E%E5%A1%94&ll=23.109%2C113.32","广州塔",RideCity.region(0)!)
verify("https://maps.apple.com/directions?source=23.109,113.32&destination=22.265,113.583","路线终点",RideCity.region(1)!)
verify("22.265，113.583","地图选点",RideCity.region(1)!)
for invalid in ["https://maps.apple.com/?center=23.1,113.3","https://maps.apple.com.invalid/?ll=23.1,113.3","https://maps.apple.com/?ll=nan,113.3",""]{
    guard case .invalid=MapPlace.parse(invalid) else{fatalError(invalid)}
}
guard case .identifier("IF123",_)=MapPlace.parse("https://maps.apple.com/place?place-id=IF123") else{fatalError()}
precondition(RideCity.locate(30,122)==nil)
guard case .short(_)=MapPlace.parse("https://maps.apple/p/example"),
      case .invalid=MapPlace.parse("https://fakemaps.apple/p/example"),
      case .invalid=AppleMapRedirect.destination("https://maps.apple.com.example/"),
      case .point(let pin)=AppleMapRedirect.destination("https://maps.apple.com/place?coordinate=22.265,113.583"),
      pin.city == RideCity.region(1)! else {fatalError("short URL")}
let extra="test,Test,121,30,96000,111000,120.9,29.9,121.1,30.1,42"
let parsed=RideCity.parse([extra,extra,extra.replacingOccurrences(of:"test,",with:"dup,"),extra+"x"].joined(separator:"\n"))
precondition(parsed.count==1 && parsed[0].slot==42 && parsed[0].point(30.01,121.01)==XY(960,1110))
print("PASS imports and region catalog")
let out=URL(fileURLWithPath:CommandLine.arguments[1])
let dir=URL(fileURLWithPath:"EdgeRide/BRouter")
for city in RideCity.allCases where city.slot<2 {
    let zh=city == RideCity.region(1)!
    let prefix=zh ? "ZH":"GZ"
    let graph=try RoadGraph(URL(fileURLWithPath:zh ? "EdgeRide/Regions/zhuhai/roads.json":"EdgeRide/roads.json"),city:city)
    let start=Date()
    let index=MapIndex(graph)
    let built=Date()
    let origin=zh ? XY(8561,7202):XY(-23585,-26711)
    let sample=index.visible(origin,halfWidth:1200,halfHeight:1500,scale:0.42)
    let expected=graph.ways.reduce(0){sum,w in
        sum+zip(w.nodes,w.nodes.dropFirst()).filter{i,j in
            let a=graph.points[i],b=graph.points[j]
            return min(a.x,b.x)<=origin.x+1200 && max(a.x,b.x)>=origin.x-1200 &&
                    min(a.y,b.y)<=origin.y+1500 && max(a.y,b.y)>=origin.y-1500
        }.count
    }
    precondition(expected==sample.roads.count && sample.captions.contains{$0.street} && sample.captions.contains{!$0.street})
    for zoom in [0.004,0.01,0.024,0.025,0.06,0.12,0.28,0.55,1.2] {
        let text=index.visible(origin,halfWidth:1200,halfHeight:1500,scale:zoom,roads:false)
        let roads=index.visible(origin,halfWidth:1200,halfHeight:1500,scale:zoom,labels:false)
        let both=index.visible(origin,halfWidth:1200,halfHeight:1500,scale:zoom)
        precondition(text.roads.isEmpty && roads.captions.isEmpty && text.captions.map(\.name)==both.captions.map(\.name) && roads.roads==both.roads)
        precondition(text.captions.allSatisfy{$0.priority<=MapIndex.labelRank(zoom)})
    }
    let begin=Date()
    var count=0
    for step in 0..<200 {
        let q=index.visible(XY(origin.x+step*10,origin.y-step*8),halfWidth:1200,halfHeight:1500,scale:0.42)
        count+=q.roads.count
    }
    print("MAP",city.id,"index ms",Int(built.timeIntervalSince(start)*1000),"mean query ms",Date().timeIntervalSince(begin)*5,"segments",count/200,"labels",sample.captions.count)
    let pairs=try JSONDecoder().decode([[XY]].self,from:Data(contentsOf:URL(fileURLWithPath:zh ? "../Zhuhai/pairs.json":"../Guangzhou/pairs.json")))
    for (i,p) in pairs.enumerated(){
        for xy in p {precondition(city.point(city.latitude(xy),city.longitude(xy))==xy)}
        guard let route=LocalRouter.plan(graph,p[0],p[1],heading:nil,directory:dir) else{fatalError("BRouter \(prefix) \(i)")}
        let alternatives=LocalRouter.options(graph,p[0],p[1],heading:nil,preferBRouter:false,directory:dir)
        guard let selected=alternatives[.smart] else{fatalError("No offline route for "+prefix)}
        let native=selected.brouter==true ? nil:selected
        let full=graph.package(route)!
        precondition(MapTransfer.region(full)==city)
        if i==0 && zh {
            let test=try RoadGraph(URL(fileURLWithPath:"EdgeRide/Regions/zhuhai/roads.json"),city:parsed[0])
            let mc=test.package(route,reroute:true)!
            let tail=Int(mc[mc.count-2])+256*Int(mc[mc.count-1])
            precondition(mc.prefix(4)==Data("MC2!".utf8) && mc[mc.count-2-tail]==85)
            try mc.write(to:out.appendingPathComponent("MC-42.emap"))
        }
        precondition(full.prefix(4)==Data((prefix+"2!").utf8))
        var packets=[full,MapTransfer.compact(full),MapTransfer.compact(graph.package(route,reroute:true)!)]
        packets.append(graph.package(selected)! )
        for (j,packet) in packets.enumerated(){
            try packet.write(to:out.appendingPathComponent("\(prefix)-\(i)-\(j).emap"))
        }
        print(prefix,i,route.metres,native.map{String($0.metres)} ?? "BRouter fallback")
    }
}
