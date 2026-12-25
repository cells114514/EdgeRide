import SwiftUI
let graph=try RoadGraph(URL(fileURLWithPath:"EdgeRide/roads.json"))
let pairs=try JSONDecoder().decode([[XY]].self,from:Data(contentsOf:URL(fileURLWithPath:"../Guangzhou/pairs.json")))
for i in pairs.indices {
    let route=try JSONDecoder().decode(RidePath.self,from:Data(contentsOf:URL(fileURLWithPath:"build/brouter/route\(i).json")))
    let compact=MapTransfer.compact(graph.package(route)!)
    let original=try Data(contentsOf:URL(fileURLWithPath:"build/brouter/route\(i).emap"))
    precondition(compact==original)
    for width:CGFloat in [288,358,780] {
        let size=CGSize(width:width,height:245)
        let v=RouteViewport(points:route.points,size:size)
        precondition(CGFloat(v.radius)*v.scale>=max(width,245)/2)
        let slice=RoadSlice(v.center,v.radius,graph)
        precondition(!slice.main.isEmpty && !slice.minor.isEmpty)
        for p in route.points {
            precondition(CGFloat(abs(p.x-v.center.x))*v.scale < width/2)
            precondition(CGFloat(abs(p.y-v.center.y))*v.scale < 245/2)
        }
    }
    print(i,"PASS viewport + BLE",compact.count)
}
