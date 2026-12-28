import SwiftUI
import CoreLocation

private struct Plot:View {
    let city:RideCity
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
                    city.graph.map { RoadSlice(view.center,view.radius,$0) }
                }.value
                if !Task.isCancelled {slice=result}
            }
        }.frame(height:245).background(Color(red:0.05,green:0.14,blue:0.17)).clipShape(RoundedRectangle(cornerRadius:16))
    }
}
struct NavigationLab:View {
    @ObservedObject var link:Bridge
    @AppStorage("gzFavoriteTarget") private var favorite=""
    @State private var city=RideCity.initial
    @State private var choseInitialCity=false
    @State private var from = -1
    @State private var to=1
    @State private var path:RidePath?
    @State private var data=Data()
    @State private var shared:Stop?
    @FocusState private var searchFocused:Bool
    @State private var info=""
    @State private var currentID=UUID()
    private var stops:[Stop]{city.stops}
    @StateObject private var origin=RouteOrigin()
    @State private var quality=""
    private func invalidate(){origin.cancel();quality="";currentID=UUID();path=nil;data=Data();info=""}
    private func plan(){
        searchFocused=false
        invalidate()
        guard shared != nil || stops.indices.contains(to),from<0 || stops.indices.contains(from) else{info="地标数据缺失，请重新选择城市。";return}
        if from < 0 {origin.find();return}
        calculate(stops[from].point)
    }
    private func calculate(_ start:XY,heading:Double?=nil){
        guard let destination=shared ?? (stops.indices.contains(to) ? stops[to]:nil) else{return}
        let end=destination.point, token=currentID
        guard start.distance(end)>20 else {info="起终点过近";return}
        let city=self.city
        info="正在计算骑行路线…"
        LocalRouter.queue.async{
            let graph=city.graph
            let route=graph.flatMap{LocalRouter.plan($0,start,end,heading:heading)}
            let packet=route.flatMap{graph?.package($0)}
            DispatchQueue.main.async{
                guard currentID==token else{return}
                guard let route else{info="未找到连通的骑行道路，请调整起终点。";expanded=true;return}
                guard let packet else{info="路线包过大，请分段规划。";expanded=true;return}
                path=route;data=packet;info=""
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
                    Plot(city:trip.city,route:trip.path,alternatives:[])
                    Text("路线为最近一次码表确认的版本。").font(.caption)
                }
            }
            Text("仅对本次连接中已发送的路线生效。共享位置后，码表报告偏航且手机连续 3 次确认时重算。明显绕行或接入缺口过大时保留原路线。").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func initialCity(){
        guard !choseInitialCity else{return}
        choseInitialCity=true
        if let fix=link.lastLocation,abs(fix.timestamp.timeIntervalSinceNow)<30,
           let current=RideCity.locate(fix.coordinate.latitude,fix.coordinate.longitude){city=current}
        else if let current=link.boardCity {city=current}
        center=city.stops.first?.point ?? XY(0,0)
    }
    private func selectCity(_ value:RideCity){
        following=false;center=value.stops.first?.point ?? XY(0,0);radius=1000
        invalidate();city=value;from = -1;to=value.stops.count>1 ? 1:0;shared=nil
    }
    private func accept(_ place:MapPlace){
        guard let selected=place.city else{return}
        invalidate();following=false;city=selected;expanded=true
        let p=selected.point(place.lat,place.lon)
        center=p;radius=600
        shared=Stop(name:place.name,x:p.x,y:p.y)
        if from == -1 {plan()} else {from = -1}
    }
    private var favoriteName:String {
        if case .point(let p)=MapPlace.parse(favorite){return p.name}
        return favorite
    }
    private var panel:some View {
        VStack(alignment:.leading,spacing:14){
            if let path {
                HStack{
                    Button("发送到码表"){link.sendRoute(data,path:path,destination:shared ?? stops[to],mode:.smart)}
                        .buttonStyle(.borderedProminent).disabled(!link.canRoute || !link.canSend(city) || link.transferring)
                    Button("清除路线"){invalidate();shared=nil}.buttonStyle(.bordered)
                }
                if !link.navMessage.isEmpty {Text(link.navMessage).font(.footnote)}
                Text("起点缺口 \(path.startGap) 米，终点缺口 \(path.endGap) 米").font(.caption).foregroundStyle(.orange)
            }
            PlaceSearch(city:city,accept:accept,link:link,focused:$searchFocused)
            if !info.isEmpty { Text(info).foregroundStyle(.orange) }
            if link.enhanced && link.metric(8)>=0 {
                LabeledContent(link.metric(9)==1 ? "模拟导航" : link.metric(13)==1 ? "已偏航" : "码表剩余",value:String(format:"%.2f km",Double(link.metric(8))/1000))
                if link.metric(13)==1 && link.metric(9)==0 {
                    Button("从当前位置重新规划至下方终点"){if from == -1 {plan()} else {from = -1;if shared==nil {plan()}}}
                }
            }
            if !favorite.isEmpty {
                Button("★ "+favoriteName){link.importText=favorite}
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
                Button("计算路线"){plan()}.buttonStyle(.borderedProminent)
                if shared != nil || stops.indices.contains(to) {
                    let target=shared ?? stops[to]
                    let key=city.place(target).link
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
            if let path {
                if path.detour {Text("路线明显绕行，请核对跨区道路和通行条件。").foregroundStyle(.orange)}
                Text(String(format:"%.3f km   ·   ",Double(path.metres)/1000)+link.packetSize(data)).font(.title3.bold())
                DisclosureGroup("沿途道路 · \(path.streets.count) 段"){
                    ForEach(path.streets.indices,id:\.self){i in
                        LabeledContent(path.streets[i],value:"\(path.lengths[i]) m").font(.footnote)
                    }
                }
            }
            if link.ready && !link.canSend(city) {Text("当前固件不支持此地区，当前可在手机预览。").font(.footnote)}
            guidance
            if link.canRoute && !link.supportsNames {Text("等待支持路名的码表固件。").font(.footnote)}
            if path==nil && !link.navMessage.isEmpty{Text(link.navMessage).font(.footnote)}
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
        .onChange(of:origin.result){f in
            guard from < 0,let f else{return}
            quality="起点精度 ±\(Int(ceil(f.horizontalAccuracy))) 米 · 计算时距定位 \(max(0,Int(-f.timestamp.timeIntervalSinceNow))) 秒"
            guard city.contains(f.coordinate.latitude,f.coordinate.longitude) else{
                info="起终点需在同一城市，请选择本市地标作为起点。";return
            }
            calculate(city.point(f.coordinate.latitude,f.coordinate.longitude),heading:f.speed>=1.5 ? f.course:nil)
        }
    }
    @State private var expanded=false
    @State private var showSettings=false
    @State private var mapSize=CGSize(width:360,height:400)
    private func fitRoute(){
        guard let path else{return}
        let view=RouteViewport(points:path.points,size:mapSize)
        following=false;center=view.center;radius=max(150,view.radius)
    }
    private var controls:some View {
        VStack {
            HStack {
                RegionChooser(city:city,select:selectCity)
                    .padding(.horizontal,15).padding(.vertical,10).background(.regularMaterial,in:Capsule())
                Spacer()
                Button {showSettings=true} label:{Image(systemName:"slider.horizontal.3").frame(width:44,height:44)}
                    .background(.regularMaterial,in:Circle()).accessibilityLabel("码表地图设置")
            }
            HStack {
                Spacer()
                VStack(spacing:0){
                    Button {following=true;locate(link.lastLocation,force:true)} label:{Image(systemName:following ? "location.fill":"location")}
                        .disabled(!link.sharing || link.lastLocation==nil).accessibilityLabel("回到当前位置")
                    Divider().frame(width:28)
                    Button {radius=max(125,radius/2)} label:{Image(systemName:"plus")}.accessibilityLabel("放大")
                    Button {radius=min(150000,radius*2)} label:{Image(systemName:"minus")}.accessibilityLabel("缩小")
                    if path != nil {
                        Button {fitRoute()} label:{Image(systemName:"arrow.up.left.and.arrow.down.right")}.accessibilityLabel("路线全览")
                    }
                }.buttonStyle(MapControl()).background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
            }
            Spacer(minLength:0)
            HStack(alignment:.bottom){
                Link("© OpenStreetMap",destination:URL(string:"https://www.openstreetmap.org/copyright")!).font(.caption2)
                Spacer()
                if !following && path==nil {
                    Button {accept(MapPlace(name:"地图中心",lat:city.latitude(center),lon:city.longitude(center)))}
                    label:{Label("去这里",systemImage:"mappin.and.ellipse").font(.subheadline.bold())}
                    .padding(11).background(.regularMaterial,in:Capsule()).disabled(mapMoving)
                }
            }
        }.padding(.horizontal,14).padding(.vertical,8).foregroundStyle(.white)
    }
    private var handle:some View {
        VStack(spacing:8){
            Capsule().fill(.secondary.opacity(0.6)).frame(width:40,height:5)
            HStack{
                Text(shared?.name ?? (path==nil ? "想去哪里？":"骑行路线")).font(.title3.bold()).lineLimit(1)
                Spacer()
                if let path {Text(String(format:"%.2f km",Double(path.metres)/1000)).bold().foregroundStyle(.cyan)}
                Image(systemName:expanded ? "chevron.down":"chevron.up").font(.caption.bold()).foregroundStyle(.secondary)
            }.padding(.horizontal,20)
        }.padding(.top,9).padding(.bottom,6).contentShape(Rectangle())
        .onTapGesture {expanded.toggle();searchFocused=false}
        .gesture(DragGesture(minimumDistance:8).onEnded{v in
            expanded=v.translation.height<0
            if !expanded {searchFocused=false}
        }).accessibilityAddTraits(.isButton)
    }
    var body:some View {
        GeometryReader { geo in
            let compact=min(geo.size.height*0.45,path==nil ? CGFloat(172):CGFloat(208))
            ZStack(alignment:.bottom){
                map.overlay {controls}
                    .padding(.bottom,max(0,compact-12))
                    .onAppear{
                        initialCity()
                        mapSize=CGSize(width:geo.size.width-32,height:max(80,geo.size.height-compact-110))
                        locate(link.lastLocation,force:true)
                    }
                    .onChange(of:link.lastLocation){fix in locate(fix)}
                    .onChange(of:path?.points){_ in if path != nil {fitRoute();expanded=false}}
                if expanded {Color.black.opacity(0.25).onTapGesture{expanded=false;searchFocused=false}}
                VStack(spacing:0){
                    handle
                    ScrollViewReader { proxy in
                        ScrollView {
                            Color.clear.frame(height:1).id("panelTop")
                            panel
                        }.scrollDismissesKeyboard(.immediately)
                        .onChange(of:path != nil){_ in proxy.scrollTo("panelTop",anchor:.top)}
                        .onChange(of:expanded){open in if !open {proxy.scrollTo("panelTop",anchor:.top)}}
                    }
                }
                .frame(height:expanded ? max(compact,geo.size.height*0.86):compact)
                .background(.thickMaterial,in:RoundedRectangle(cornerRadius:24,style:.continuous))
                .clipShape(RoundedRectangle(cornerRadius:24,style:.continuous))
                .shadow(color:.black.opacity(0.24),radius:12,y:-3)
            }.animation(.spring(response:0.32,dampingFraction:0.88),value:expanded)
        }.tint(.cyan)
        .onChange(of:searchFocused){if $0 {expanded=true}}
        .onChange(of:link.importText){if !$0.isEmpty {showSettings=false;expanded=true}}
        .sheet(isPresented:$showSettings){settings}
        .onDisappear{searchFocused=false;origin.cancel()}
        .toolbar {
            ToolbarItemGroup(placement:.keyboard) {
                Spacer()
                Button("完成"){searchFocused=false}
            }
        }
    }

    @State private var center=RideCity.initial.stops.first?.point ?? XY(0,0)
    @State private var following=true
    private func locate(_ fix:CLLocation?,force:Bool=false){
        guard following,link.sharing,let fix,abs(fix.timestamp.timeIntervalSinceNow)<15 else{return}
        let c=fix.coordinate
        guard let selected=RideCity.locate(c.latitude,c.longitude) else{return}
        if selected != city {guard shared==nil && path==nil else{return};selectCity(selected);following=true;center=city.point(c.latitude,c.longitude)}
        let point=city.point(c.latitude,c.longitude)
        if force || center.distance(point)>Double(radius)*0.22 {center=point}
    }
    @State private var radius=1000
    @State private var mapMoving=false
    private func choice(_ index:Int,_ commands:[String])->Binding<Int>{
        Binding(get:{link.metric(index)},set:{link.command(commands[$0])})
    }
    private var map:some View {
        SmoothMap(city:city,center:center,radius:radius,route:path?.points ?? [],
                  destination:shared?.point ?? path?.points.last,fix:link.sharing ? link.lastLocation:nil,
                  moving:{ active in
                      mapMoving=active
                      if active {following=false}
                  },settled:{ point,meters in center=point;radius=meters })
        .overlay {
            if !following && path==nil {
                Circle().stroke(.white,lineWidth:2).frame(width:16,height:16).shadow(radius:2).allowsHitTesting(false)
            }
        }
    }
    private var settings:some View {
        NavigationStack{
            ScrollView{
                VStack(alignment:.leading,spacing:14){

                    if link.enhanced && link.canRoute {
                        if link.localRoads {
                            Label((link.boardCity?.rawValue ?? "")+"底图已就绪 · 共享位置后可直接看周边",systemImage:"map.fill").font(.footnote)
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
                            Button(link.metric(9)==1 ? "结束模拟":"模拟示例路线"){
                                if link.metric(9)==1 {link.cancelRoute()} else {link.command("PLAY")}
                            }
                        }.buttonStyle(.bordered).disabled(link.transferring || link.recording || link.metric(15)==1)
                        Text("模拟会替换当前屏幕路线，不写入骑行记录。可从 SD 卡重新载入上次缓存。").font(.footnote).foregroundStyle(.secondary)
                    } else {Text("连接新版码表后可设置视图、读取路线或模拟导航。").foregroundStyle(.secondary)}
                }.padding()
            }.navigationTitle("码表地图").navigationBarTitleDisplayMode(.inline)
            .toolbar{Button("完成"){showSettings=false}}
        }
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
struct OfflinePin:View {
    let place:MapPlace
    let city:RideCity
    @State private var slice:RoadSlice?
    @State private var missing=false
    var body:some View {
        ZStack{
            Color(red:0.05,green:0.14,blue:0.17)
            if let slice {
                Canvas{ctx,size in
                    let scale=max(size.width,size.height)/800
                    ctx.translateBy(x:size.width/2,y:size.height/2)
                    ctx.scaleBy(x:scale,y:scale)
                    ctx.stroke(slice.minor,with:.color(.white.opacity(0.42)),lineWidth:1/scale)
                    ctx.stroke(slice.main,with:.color(.mint),lineWidth:2/scale)
                }
                Circle().fill(.orange).frame(width:13,height:13).overlay(Circle().stroke(.white,lineWidth:2))
                if slice.main.isEmpty && slice.minor.isEmpty {
                    Text("附近暂无离线道路").foregroundStyle(.white).offset(y:36)
                }
                VStack{Spacer();Text("© OpenStreetMap contributors · ODbL").font(.caption2).foregroundStyle(.white)}
            }else if missing {Text("路网未加载")}else{ProgressView()}
        }.task(id:place.id){
            let p=city.point(place.lat,place.lon)
            let result=await Task.detached(priority:.userInitiated){city.graph.map{RoadSlice(p,400,$0)}}.value
            if !Task.isCancelled {slice=result;missing=result==nil}
        }
    }
}

private struct RegionChooser:View {
    let city:RideCity
    let select:(RideCity)->Void
    @State private var open=false
    @State private var query=""
    var body:some View {
        Button {query="";open=true} label:{
            HStack {Text(city.rawValue);Image(systemName:"chevron.down")}
        }.sheet(isPresented:$open){
            NavigationStack {
                List(RideCity.allCases.filter{query.isEmpty || $0.rawValue.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)}){ item in
                    Button {
                        if item != city {select(item)}
                        open=false
                    } label:{
                        HStack {Text(item.rawValue);Spacer();if item==city {Image(systemName:"checkmark")}}
                    }
                }.navigationTitle("离线地区").searchable(text:$query,prompt:"地区名称或编号标识")
                .toolbar {Button("关闭"){open=false}}
            }
        }
    }
}

private struct MapControl:ButtonStyle {
    func makeBody(configuration:Configuration)->some View {
        configuration.label.font(.headline).frame(width:44,height:42)
            .opacity(configuration.isPressed ? 0.5:1)
    }
}
