import SwiftUI
import CoreLocation

struct Stop:Decodable,Hashable {
    let name:String, x:Int, y:Int
    var point:XY {XY(x,y)}
}
enum Zhuhai {
    static let graph:RoadGraph? = {
        guard let url=Bundle.main.url(forResource:"roads",withExtension:"json") else{return nil}
        return try? RoadGraph(url)
    }()
    static let stops:[Stop] = {
        guard let url=Bundle.main.url(forResource:"stops",withExtension:"json"),
              let data=try? Data(contentsOf:url) else{return []}
        return (try? JSONDecoder().decode([Stop].self,from:data)) ?? []
    }()
    static func destination(_ raw:String)->Stop? {
        let str=raw.removingPercentEncoding ?? raw
        let found=stops.filter {str.contains($0.name) || ($0.name=="日月贝" && str.contains("珠海大剧院"))}
        if found.count==1 {return found[0]}
        let value=str.trimmingCharacters(in:.whitespacesAndNewlines)
        let fields=value.split(separator:",").map{String($0).trimmingCharacters(in:.whitespaces)}
        guard fields.count==2,let lat=Double(fields[0]),let lon=Double(fields[1]),
              (21.93...22.43).contains(lat),(113.06...113.69).contains(lon) else{return nil}
        let p=XY.gps(lat,lon)
        return Stop(name:"分享坐标",x:p.x,y:p.y)
    }
}
private struct Plot:View {
    let route:RidePath, alternatives:[RidePath]
    @State private var slice:RoadSlice?
    var body:some View {
        GeometryReader { frame in
            let view=RouteViewport(points:alternatives.flatMap{$0.points}+route.points,size:frame.size)
            Canvas { ctx,size in
                func screen(_ pt:XY)->CGPoint {
                    CGPoint(x:size.width/2+CGFloat(pt.x-view.center.x)*view.scale,
                            y:size.height/2-CGFloat(pt.y-view.center.y)*view.scale)
                }
                if let slice, slice.center==view.center, slice.radius==view.radius {
                    var base=ctx
                    base.translateBy(x:size.width/2,y:size.height/2)
                    base.scaleBy(x:view.scale,y:view.scale)
                    let wide=view.radius>6500
                    base.stroke(slice.minor,with:.color(.white.opacity(wide ? 0.13:0.24)),lineWidth:(wide ? 0.55:0.85)/view.scale)
                    base.stroke(slice.main,with:.color(.white.opacity(0.42)),lineWidth:(wide ? 0.95:1.5)/view.scale)
                }
                for other in alternatives where other.points != route.points {
                    var ghost=Path();ghost.addLines(other.points.map(screen))
                    ctx.stroke(ghost,with:.color(.white.opacity(0.55)),style:StrokeStyle(lineWidth:2,dash:[5,4]))
                }
                var path=Path();path.addLines(route.points.map(screen))
                ctx.stroke(path,with:.color(.mint),style:StrokeStyle(lineWidth:4,lineCap:.round,lineJoin:.round))
                for p in [route.points.first!,route.points.last!] {
                    let v=screen(p)
                    ctx.fill(Path(ellipseIn:CGRect(x:v.x-6,y:v.y-6,width:12,height:12)),with:.color(p==route.points.first! ? .white:.orange))
                }
            }
            .task(id:view) {
                let result=await Task.detached(priority:.userInitiated) {
                    Zhuhai.graph.map { RoadSlice(view.center,view.radius,$0) }
                }.value
                if !Task.isCancelled {slice=result}
            }
        }.frame(height:245).background(Color(red:0.05,green:0.14,blue:0.17)).clipShape(RoundedRectangle(cornerRadius:16))
    }
}
struct NavigationLab:View {
    @ObservedObject var link:Bridge
    @AppStorage("favoriteTarget") private var favorite=""
    @State private var from=0
    @State private var to=1
    @AppStorage("brouterTrial") private var useBRouter=true
    @State private var mode=RideMode.smart
    @State private var options=[RideMode:(RidePath,Data)]()
    private var path:RidePath? {options[mode]?.0}
    private var data:Data {options[mode]?.1 ?? Data()}
    @State private var shared:Stop?
    @FocusState private var searchFocused:Bool
    @State private var input=""
    @State private var info=""
    @State private var currentID=UUID()
    private var stops:[Stop]{Zhuhai.stops}
    @StateObject private var origin=RouteOrigin()
    @State private var quality=""
    private func invalidate(){origin.cancel();quality="";currentID=UUID();options=[:];info=""}
    private func plan(){
        searchFocused=false
        invalidate()
        guard stops.indices.contains(to) else{return}
        if from < 0 {origin.find();return}
        calculate(stops[from].point)
    }
    private func calculate(_ start:XY,heading:Double?=nil){
        let end=(shared ?? stops[to]).point, token=currentID
        guard start.distance(end)>20 else {info="起终点过近";return}
        let trial=useBRouter
        info=trial ? "BRouter 正在离线计算…" : "正在离线计算…"
        LocalRouter.queue.async{
            let graph=Zhuhai.graph
            var candidates=[RideMode:RidePath]()
            if trial,let graph {
                candidates[.smart]=LocalRouter.plan(graph,start,end,heading:heading)
            } else if !trial {
                candidates=graph?.alternatives(start,end,heading:heading) ?? [:]
            }
            let choices=candidates
            let result=choices.compactMapValues{route in graph?.package(route).map{(route,$0)}}
            DispatchQueue.main.async{
                guard currentID==token else{return}
                guard !result.isEmpty else {
                    if trial && choices.isEmpty {
                        info="BRouter 未返回可用路线。请核对起终点，或切换到原有引擎重试。";return
                    }
                    info=choices.isEmpty ? "没有找到连通的骑行道路。请检查起终点附近道路及桥隧通行条件。" : "路线包过大，请分段规划。";return
                }
                options=result
                if result[mode]==nil {mode=RideMode.allCases.first{result[$0] != nil} ?? .smart}
                info=""
            }
        }
    }
    private var preferences:some View {
        VStack(alignment:.leading,spacing:10){
            Picker("方案",selection:$mode){
                ForEach(RideMode.allCases,id:\.self){m in Text(m.rawValue).tag(m)}
            }.pickerStyle(.segmented)
            if !options.isEmpty {
                HStack(alignment:.top,spacing:5){
                    ForEach(RideMode.allCases,id:\.self){m in
                        Button{mode=m}label:{
                            VStack(spacing:5){
                                if let r=options[m]?.0 {
                                    Text(String(format:"%.2f km",Double(r.metres)/1000)).bold()
                                    Text("\(r.streets.count) 段道路").font(.caption)
                                }else{Text("无路线")}
                            }.frame(maxWidth:.infinity).padding(.vertical,9)
                             .background(mode==m ? Color.mint.opacity(0.16):Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:9))
                        }.disabled(options[m]==nil)
                    }
                }.font(.subheadline).monospacedDigit()
                Text("实线为所选方案，虚线为其他走法。道路重合时仅显示实线。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var guidance:some View {
        VStack(alignment:.leading,spacing:6){
            Toggle("自动偏航重算",isOn:$link.autoRoute)
            if let trip=link.activeTrip {
                Label("码表 · "+trip.destination.name+" · "+(trip.path.brouter==true ? "BRouter":trip.mode.rawValue),systemImage:"location.north.fill")
                Text(String(format:"当前路线 %.2f km",Double(trip.path.metres)/1000)).monospacedDigit()
                DisclosureGroup("查看码表当前路线") {
                    Plot(route:trip.path,alternatives:[])
                    Text("路线为最近一次码表确认的版本。").font(.caption)
                }
            }
            Text("仅对本次连接中已发送的路线生效。共享位置后，码表报告偏航且手机连续 3 次确认时重算。明显绕行或接入缺口过大时保留原路线。").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func parse(_ text:String){
        searchFocused=false
        invalidate()
        guard let dest=Zhuhai.destination(text) else {shared=nil;info="无法确定地点，请选地标或粘贴 WGS84 纬度,经度。";return}
        shared=dest
        if from == -1 {plan()} else {from = -1}
    }
    var body:some View{
        NavigationStack{
            ScrollView{
                VStack(alignment:.leading,spacing:14){
                    Label("珠海 · 离线试算",systemImage:"map").foregroundStyle(.mint)
                    if link.enhanced && link.metric(8)>=0 {
                        LabeledContent(link.metric(9)==1 ? "模拟导航" : link.metric(13)==1 ? "已偏航" : "码表剩余",value:String(format:"%.2f km",Double(link.metric(8))/1000))
                        if link.metric(13)==1 && link.metric(9)==0 {
                            Button("从当前位置重新规划至下方终点"){if from == -1 {plan()} else {from = -1;if shared==nil {plan()}}}
                        }
                    }
                    if !favorite.isEmpty {
                        Button("★ "+favorite){parse(favorite)}
                    }
                    Picker("起点",selection:$from){
                        Text("当前位置").tag(-1)
                        ForEach(stops.indices,id:\.self){i in Text(stops[i].name).tag(i)}
                    }.onChange(of:from){_ in if shared==nil {invalidate()} else {plan()} }
                    if let shared {
                        HStack{Text("终点  "+shared.name);Spacer();Button("重选"){self.shared=nil;invalidate()}}
                    } else {
                        Picker("终点",selection:$to){
                            ForEach(stops.indices,id:\.self){i in Text(stops[i].name).tag(i)}
                        }.onChange(of:to){_ in invalidate()}
                    }
                    HStack{
                        TextField("地标或 WGS84 纬度,经度",text:$input).textFieldStyle(.roundedBorder)
                            .focused($searchFocused)
                            .submitLabel(.search)
                            .onSubmit {parse(input)}
                        Button("识别"){parse(input)}
                    }
                    Picker("离线引擎",selection:$useBRouter){
                        Text("BRouter").tag(true)
                        Text("EdgeRide").tag(false)
                    }.pickerStyle(.segmented).onChange(of:useBRouter){_ in invalidate()}
                    if useBRouter {
                        Text("Trekking · 离线试用　路名由本地地图匹配，步道可能需要推行。").font(.footnote).foregroundStyle(.secondary)
                    } else {preferences}
                    HStack{
                        Button("计算路线"){plan()}.buttonStyle(.borderedProminent)
                        if stops.indices.contains(to) {
                            let target=shared ?? stops[to]
                            let key=target.name=="分享坐标" ? "\(22.2+Double(target.y)/110750),\(113.5+Double(target.x)/103100)" : target.name
                            Button(favorite==key ? "取消收藏":"收藏终点"){favorite=favorite==key ? "":key}
                        }
                    }
                    if from < 0 {
                        Text(link.sharing ? "共享已开启 · "+link.detail : "算路仅使用手机定位，无需开启共享").font(.footnote).foregroundStyle(.secondary)
                        if !origin.status.isEmpty {Text(origin.status).foregroundStyle(.orange)}
                        if let f=origin.candidate {
                            Button("使用估算起点（±\(Int(ceil(f.horizontalAccuracy))) 米）"){origin.consider(f,confirmed:true)}
                        }
                        if origin.waiting {Button("取消定位"){invalidate()}}
                        if !quality.isEmpty {Text(quality).font(.footnote)}
                    }
                    if !info.isEmpty { Text(info).foregroundStyle(.orange) }
                    if let path {
                        Plot(route:path,alternatives:options.values.map{$0.0})
                        if path.detour {Text("路线明显绕行，请核对跨区道路和通行条件。").foregroundStyle(.orange)}
                        Text(String(format:"%.3f km   ·   ",Double(path.metres)/1000)+link.packetSize(data)).font(.title3.bold())
                        Text("起点缺口 \\(path.startGap) 米，终点缺口 \\(path.endGap) 米。缺口不含在里程内。").foregroundStyle(.orange)
                        DisclosureGroup("沿途道路 · \(path.streets.count) 段"){
                            ForEach(path.streets.indices,id:\.self){i in
                                LabeledContent(path.streets[i],value:"\(path.lengths[i]) m").font(.footnote)
                            }
                        }
                        Button(link.localRoads ? "发送路线和路名":"发送路线和沿途道路"){link.sendRoute(data,path:path,destination:shared ?? stops[to],mode:mode)}.buttonStyle(.borderedProminent).disabled(!link.canRoute || !link.supportsNames || link.transferring)
                    }
                    guidance
                    if link.canRoute && !link.supportsNames {Text("等待支持路名的码表固件。").font(.footnote)}
                    if !link.navMessage.isEmpty{Text(link.navMessage).font(.footnote)}
                    if link.canRoute {
                        HStack{
                            Button("显示导航页"){link.command("TRACK")}
                            Button("结束导航"){link.cancelRoute()}
                        }.buttonStyle(.bordered)
                    } else {Text("可离线预览。发送需连接支持导航的码表。")}
                    Text("测试路网 · 未实骑核验。请按现场标志通行。岛屿、桥隧及口岸可能不连通。").font(.footnote).foregroundStyle(.secondary)
                    Link("© OpenStreetMap contributors · ODbL",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
                }.padding()
                .background(Color.clear.contentShape(Rectangle()).onTapGesture {searchFocused=false})
            }.navigationTitle("导航")
                .scrollDismissesKeyboard(.immediately)
                .toolbar {
                    ToolbarItemGroup(placement:.keyboard) {
                        Spacer()
                        Button("完成"){searchFocused=false}
                    }
                }
                .onChange(of:origin.result){f in
                    guard from < 0,let f else{return}
                    quality="起点精度 ±\(Int(ceil(f.horizontalAccuracy))) 米 · 计算时距定位 \(max(0,Int(-f.timestamp.timeIntervalSinceNow))) 秒"
                    guard (21.93...22.43).contains(f.coordinate.latitude),(113.06...113.69).contains(f.coordinate.longitude) else{
                        info="当前位置在珠海测试范围外，请选择珠海地标起点。";return
                    }
                    calculate(XY.gps(f.coordinate.latitude,f.coordinate.longitude),heading:f.speed>=1.5 ? f.course:nil)
                }
                .onDisappear{searchFocused=false;origin.cancel()}
                .onAppear{if !link.importText.isEmpty {parse(link.importText);link.importText=""}}
                .onChange(of:link.importText){t in if !t.isEmpty{parse(t);link.importText=""}}
        }.tint(.mint)
    }
}

private struct RoadSlice {
    let center:XY
    let radius:Int
    var minor=Path(),main=Path()
    init(_ p:XY,_ r:Int,_ graph:RoadGraph){
        center=p;radius=r
        for way in graph.ways {
            for (i,j) in zip(way.nodes,way.nodes.dropFirst()){
                let a=graph.points[i],b=graph.points[j]
                if min(a.x,b.x)>p.x+r || max(a.x,b.x)<p.x-r || min(a.y,b.y)>p.y+r || max(a.y,b.y)<p.y-r {continue}
                let u=CGPoint(x:a.x-p.x,y:p.y-a.y),v=CGPoint(x:b.x-p.x,y:p.y-b.y)
                if way.kind<=2 {main.move(to:u);main.addLine(to:v)}
                else {minor.move(to:u);minor.addLine(to:v)}
            }
        }
    }
}
struct StreetMap:View {
    @ObservedObject var link:Bridge
    @Binding var tab:Int
    @State private var center=XY(8561,7202)
    @State private var following=true
    private func locate(_ fix:CLLocation?,force:Bool=false){
        guard following,link.sharing,let fix,abs(fix.timestamp.timeIntervalSinceNow)<15 else{return}
        let c=fix.coordinate
        guard (21.93...22.43).contains(c.latitude),(113.06...113.69).contains(c.longitude) else{return}
        let point=XY.gps(c.latitude,c.longitude)
        if force || center.distance(point)>Double(radius)*0.22 {center=point}
    }
    @State private var radius=1000
    @State private var slice:RoadSlice?
    @State private var failed=false
    @GestureState private var offset=CGSize.zero
    private func choice(_ index:Int,_ commands:[String])->Binding<Int>{
        Binding(get:{link.metric(index)},set:{link.command(commands[$0])})
    }
    private var map:some View {
        GeometryReader{ frame in
            let scale=max(frame.size.width,frame.size.height)/CGFloat(2*radius)
            ZStack{
                Color(red:0.05,green:0.14,blue:0.17)
                if let slice {
                    Canvas{ctx,size in
                        ctx.translateBy(x:size.width/2,y:size.height/2)
                        ctx.scaleBy(x:scale,y:scale)
                        ctx.stroke(slice.minor,with:.color(.white.opacity(0.36)),lineWidth:1/scale)
                        ctx.stroke(slice.main,with:.color(.mint.opacity(0.72)),lineWidth:2/scale)
                        for stop in Zhuhai.stops {
                            let p=CGPoint(x:stop.x-slice.center.x,y:slice.center.y-stop.y)
                            var label=ctx
                            label.translateBy(x:p.x,y:p.y)
                            label.scaleBy(x:1/scale,y:1/scale)
                            label.draw(Text(stop.name).font(.caption.bold()).foregroundColor(.white),at:.zero)
                        }
                    }.offset(offset)
                } else if failed {Text("路网未加载")} else {ProgressView()}
                Circle().stroke(.orange,lineWidth:2).frame(width:22,height:22)
                if link.sharing,let fix=link.lastLocation,let slice {
                    let point=XY.gps(fix.coordinate.latitude,fix.coordinate.longitude)
                    TimelineView(.periodic(from:.now,by:1)){ tick in
                        let phase=MarkerPhase.at(age:tick.date.timeIntervalSince(fix.timestamp))
                        let color:Color=phase == .current ? .cyan : phase == .fading ? .cyan.opacity(0.55) : .gray
                        ZStack(alignment:.topLeading){
                            Circle().fill(color).frame(width:13,height:13)
                                .overlay(Circle().stroke(.white.opacity(0.85),lineWidth:1.5))
                                .position(x:frame.size.width/2+CGFloat(point.x-slice.center.x)*scale+offset.width,
                                          y:frame.size.height/2+CGFloat(slice.center.y-point.y)*scale+offset.height)
                            if phase == .stale {
                                Text("定位更新中").font(.caption.bold()).padding(7)
                                    .background(.black.opacity(0.75),in:Capsule()).padding(8)
                            }
                        }
                    }.allowsHitTesting(false)
                }
            }.clipped().contentShape(Rectangle())
            .gesture(DragGesture().updating($offset){v,o,_ in o=v.translation}.onEnded{v in
                following=false
                center=XY(min(19500,max(-45000,center.x-Int(v.translation.width/scale))),
                          min(25400,max(-29900,center.y+Int(v.translation.height/scale))))
            })
        }.frame(height:265).clipShape(RoundedRectangle(cornerRadius:18))
        .task(id:"\(center.x)/\(center.y)/\(radius)"){
            let p=center,r=radius
            let result=await Task.detached(priority:.userInitiated){Zhuhai.graph.map{RoadSlice(p,r,$0)}}.value
            if !Task.isCancelled {slice=result;failed=result==nil}
        }
    }
    var body:some View {
        NavigationStack{
            ScrollView{
                VStack(alignment:.leading,spacing:14){
                    HStack{
                        Menu("珠海地标"){ForEach(Zhuhai.stops,id:\.self){s in Button(s.name){following=false;center=s.point}}}
                        Spacer()
                        Button{following=true;locate(link.lastLocation,force:true)}label:{Image(systemName:following ? "location.fill":"location")}
                            .disabled(!link.sharing || link.lastLocation==nil).accessibilityLabel("回到当前位置")
                        Button{radius=min(16000,radius*2)}label:{Image(systemName:"minus.circle")}
                        Text("\(radius*2) m").monospacedDigit()
                        Button{radius=max(125,radius/2)}label:{Image(systemName:"plus.circle")}
                    }.font(.headline)
                    map
                        .onAppear{locate(link.lastLocation,force:true)}
                        .onChange(of:link.lastLocation){fix in locate(fix)}
                    Button("将中心点设为终点"){
                        link.importText="\(22.2+Double(center.y)/110750),\(113.5+Double(center.x)/103100)"
                        tab=1
                    }.buttonStyle(.borderedProminent).disabled(slice?.center != center)
                    Link("© OpenStreetMap contributors · ODbL",destination:URL(string:"https://www.openstreetmap.org/copyright")!).font(.caption)
                    Divider()
                    Text("码表地图").font(.headline)
                    if link.enhanced && link.canRoute {
                        if link.localRoads {
                            Label("珠海底图已内置 · 共享位置后可直接看周边",systemImage:"map.fill").font(.footnote)
                            Button("打开码表地图"){link.command("TRACK")}.buttonStyle(.bordered)
                        }
                        Picker("视图",selection:choice(10,["FOLLOW","OVERVIEW"])){
                            Text("跟随").tag(0);Text("全览").tag(1)
                        }.pickerStyle(.segmented)
                        Picker("朝向",selection:choice(11,["HEADING","NORTH"])){
                            Text("前进方向朝上").tag(0);Text("北向上").tag(1)
                        }.pickerStyle(.segmented).disabled(link.metric(10)==1)
                        Picker("缩放",selection:choice(12,["AUTOZOOM","CLOSEUP","WIDE"])){
                            Text("自动").tag(0);Text("路口").tag(1);Text("广域").tag(2)
                        }.pickerStyle(.segmented).disabled(link.metric(10)==1)
                        Text(link.metric(15)==1 ? "正在写入 SD 卡…" : link.metric(7)==1 ? "SD 卡已挂载 · 空闲时缓存最近发送的路线":"未挂载 SD 卡").font(.footnote)
                        HStack{
                            Button("读取 SD 路线"){link.command("RECALL")}.disabled(link.metric(7)==0)
                            Button(link.metric(9)==1 ? "结束模拟":"模拟珠海骑行"){
                                if link.metric(9)==1 {link.cancelRoute()} else {link.command("PLAY")}
                            }
                        }.buttonStyle(.bordered).disabled(link.transferring || link.recording || link.metric(15)==1)
                        Text("模拟会替换当前屏幕路线，不写入骑行记录。可从 SD 卡重新载入上次缓存。").font(.footnote).foregroundStyle(.secondary)
                    } else {Text("连接新版码表后可设置视图、读取路线或模拟导航。").foregroundStyle(.secondary)}
                }.padding()
            }.navigationTitle("离线地图")
        }
    }
}
