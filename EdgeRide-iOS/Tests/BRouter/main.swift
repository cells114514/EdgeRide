import Foundation
let dir=URL(fileURLWithPath:"EdgeRide/BRouter")
let g=try RoadGraph(URL(fileURLWithPath:"EdgeRide/roads.json"))
let pairs=try JSONDecoder().decode([[XY]].self,from:Data(contentsOf:URL(fileURLWithPath:"../Guangzhou/pairs.json")))
var passed=0
for (i,p) in pairs.enumerated(){
    let now=Date()
    guard let r=LocalRouter.plan(g,p[0],p[1],heading:nil,directory:dir) else {print(i,"no result");continue}
    let elapsed=Date().timeIntervalSince(now)
    precondition(r.streets.count==r.lengths.count && !r.streets.isEmpty && r.brouter==true)
    let full=g.package(r)!,mini=MapTransfer.compact(full)
    let reroute=MapTransfer.compact(g.package(r,reroute:true)!)
    print(i,r.metres,r.startGap,r.endGap,r.points.count,r.streets.count,mini.count,elapsed)
    let base="build/brouter/route"+String(i)
    try JSONEncoder().encode(r).write(to:URL(fileURLWithPath:base+".json"))
    try mini.write(to:URL(fileURLWithPath:base+".emap"))
    try reroute.write(to:URL(fileURLWithPath:base+"-auto.emap"))
    passed+=1
}
precondition(passed==pairs.count)
