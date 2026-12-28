import Foundation

struct MapPlace:Identifiable,Hashable {
    let name:String
    let lat:Double,lon:Double
    var detail=""
    var id:String {"\(name)|\(lat)|\(lon)"}
    var city:RideCity? {RideCity.locate(lat,lon)}
    var link:String {
        var parts=URLComponents(string:"https://maps.apple.com/place")!
        parts.queryItems=[URLQueryItem(name:"coordinate",value:"\(lat),\(lon)"),URLQueryItem(name:"name",value:name)]
        return parts.string ?? "\(lat),\(lon)"
    }
    static func coordinates(_ raw:String,name:String="地图选点")->MapPlace? {
        let fields=raw.replacingOccurrences(of:"，",with:",").components(separatedBy:",")
            .map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}
        guard fields.count==2,let lat=Double(fields[0]),let lon=Double(fields[1]),
              (-90...90).contains(lat),(-180...180).contains(lon) else{return nil}
        return MapPlace(name:name.isEmpty ? "地图选点":String(name.prefix(90)),lat:lat,lon:lon)
    }
    enum Input {case short(URL),point(MapPlace),query(String),identifier(String,String),invalid}
    static func parse(_ raw:String)->Input {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,text.utf8.count<=8192 else{return .invalid}
        if let p=coordinates(text){return .point(p)}
        guard let start=text.range(of:"https?://|maps://",options:[.regularExpression,.caseInsensitive]) else{
            return text.count<=100 && !text.contains("://") ? .query(text):.invalid
        }
        let token=String(text[start.lowerBound...].prefix{!$0.isWhitespace})
        guard let parts=URLComponents(string:token),parts.user==nil,parts.password==nil,parts.port==nil else{return .invalid}
        let host=parts.host?.lowercased() ?? ""
        if parts.scheme?.lowercased()=="https",host=="maps.apple" || host.hasSuffix(".maps.apple"),
           let url=parts.url,!parts.path.isEmpty {return .short(url)}
        guard host=="maps.apple.com" || parts.scheme?.lowercased()=="maps" else{return .invalid}
        func field(_ key:String)->String? {
            parts.queryItems?.first{$0.name.lowercased()==key}?.value?.trimmingCharacters(in:.whitespacesAndNewlines)
        }
        let name=field("name") ?? field("q") ?? field("address") ?? "地图选点"
        // The viewport center and the starting point are never destinations.
        if let dest=field("destination") ?? field("daddr") {
            if let p=coordinates(dest,name:field("name") ?? "路线终点"){return .point(p)}
            return dest.isEmpty ? .invalid:.query(dest)
        }
        if parts.path=="/search",let query=field("query"),!query.isEmpty{return .query(query)}
        if let value=field("coordinate") ?? field("ll"){
            guard let p=coordinates(value,name:name) else{return .invalid}
            return .point(p)
        }
        if let id=field("place-id") ?? field("auid"),!id.isEmpty{return .identifier(id,name)}
        if let p=coordinates(name){return .point(p)}
        return name=="地图选点" || name.isEmpty ? .invalid:.query(name)
    }
}

// Read the first redirect only. Never follow arbitrary destinations from shared text.
final class AppleMapRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void){
        completionHandler(nil)
    }
    static func destination(_ location:String)->MapPlace.Input {
        guard let c=URLComponents(string:location),c.scheme=="https",c.host?.lowercased()=="maps.apple.com",
              c.user==nil,c.password==nil,c.port==nil else{return .invalid}
        return MapPlace.parse(location)
    }
    static func resolve(_ url:URL) async throws -> MapPlace.Input {
        guard case .short(let approved)=MapPlace.parse(url.absoluteString),approved==url else{return .invalid}
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest=10
        config.httpShouldSetCookies=false
        let session=URLSession(configuration:config,delegate:AppleMapRedirect(),delegateQueue:nil)
        defer{session.invalidateAndCancel()}
        let (_,response)=try await session.data(from:url)
        guard let http=response as? HTTPURLResponse,[301,302,303,307,308].contains(http.statusCode),
              let location=http.value(forHTTPHeaderField:"Location") else{return .invalid}
        return destination(location)
    }
}

#if os(iOS)
import MapKit
import UniformTypeIdentifiers
import SwiftUI
import AppIntents

struct ImportRidePlace:AppIntent {
    static var title:LocalizedStringResource="用 EdgeRide 规划到这里"
    static var description=IntentDescription("接收苹果地图分享的地点，在 EdgeRide 确认骑行终点。")
    static var openAppWhenRun:Bool=true
    static var parameterSummary:some ParameterSummary {
        Summary("用 EdgeRide 规划到 \(\.$place)")
    }
    @Parameter(title:"地点") var place:CLPlacemark
    @MainActor func perform() async throws -> some IntentResult {
        guard let c=place.location?.coordinate,CLLocationCoordinate2DIsValid(c) else {
            throw NSError(domain:"EdgeRide",code:1,userInfo:[NSLocalizedDescriptionKey:"此地点没有坐标，请在地图上长按落针。"])
        }
        let value=MapPlace(name:place.name ?? "地图选点",lat:c.latitude,lon:c.longitude)
        UserDefaults.standard.set(value.link,forKey:"pendingRidePlace")
        return .result()
    }
}

struct ImportRideLink:AppIntent {
    static var title:LocalizedStringResource="用 EdgeRide 打开地图链接"
    static var openAppWhenRun:Bool=true
    @Parameter(title:"苹果地图链接或分享文本") var text:String
    @MainActor func perform() async throws -> some IntentResult {
        guard text.utf8.count<=8192, !text.isEmpty else {
            throw NSError(domain:"EdgeRide",code:2,userInfo:[NSLocalizedDescriptionKey:"请分享单个地点链接。"])
        }
        UserDefaults.standard.set(text,forKey:"pendingRidePlace")
        return .result()
    }
}

struct Stop:Decodable,Hashable {
    let name:String, x:Int, y:Int
    var point:XY {XY(x,y)}
}
extension RideCity {
    private func loadGraph()->RoadGraph? {
        guard let url=Bundle.main.url(forResource:"roads",withExtension:"json",subdirectory:folder) else{return nil}
        return try? RoadGraph(url,city:self)
    }
    private static let cache=NSCache<NSString,RoadGraph>()
    private static let lock=NSLock()
    var graph:RoadGraph? {
        Self.lock.lock()
        defer{Self.lock.unlock()}
        if let g=Self.cache.object(forKey:id as NSString){return g}
        guard let g=loadGraph() else{return nil}
        Self.cache.countLimit=2
        Self.cache.setObject(g,forKey:id as NSString)
        return g
    }
    private static let landmarks=Dictionary(uniqueKeysWithValues:allCases.map{city -> (RideCity,[Stop]) in
        guard let url=Bundle.main.url(forResource:"stops",withExtension:"json",subdirectory:city.folder),
              let data=try? Data(contentsOf:url),let stops=try? JSONDecoder().decode([Stop].self,from:data) else{return (city,[])}
        return (city,stops)
    })
    var stops:[Stop]{Self.landmarks[self] ?? []}
    func place(_ stop:Stop)->MapPlace {
        MapPlace(name:stop.name,lat:latitude(stop.point),lon:longitude(stop.point),detail:rawValue+" · 离线地标")
    }
    func offline(_ text:String)->[MapPlace] {
        var hits=stops.filter{$0.name.localizedCaseInsensitiveContains(text)}.map(place)
        var names=Set(hits.map(\.name))
        for label in labels where label.name.localizedCaseInsensitiveContains(text) {
            if names.contains(label.name) && hits.contains(where:{$0.name==label.name && point($0.lat,$0.lon).distance(label.point)<250}) {continue}
            names.insert(label.name)
            hits.append(MapPlace(name:label.name,lat:latitude(label.point),lon:longitude(label.point),detail:rawValue+" · 离线地点，请核对入口"))
            if hits.count>=20 {return hits}
        }
        guard let graph else{return hits}
        for way in graph.ways where way.name.localizedCaseInsensitiveContains(text) && !way.nodes.isEmpty {
            guard names.insert(way.name).inserted else{continue}
            let p=graph.points[way.nodes[way.nodes.count/2]]
            hits.append(MapPlace(name:way.name,lat:latitude(p),lon:longitude(p),detail:"道路参考点 · 请核对位置"))
            if hits.count>=20{break}
        }
        return hits
    }
}

struct PlacePreview:View {
    let place:MapPlace
    let accept:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var useApple=false
    @State private var region:MKCoordinateRegion
    init(place:MapPlace,accept:@escaping ()->Void){
        self.place=place;self.accept=accept
        _region=State(initialValue:MKCoordinateRegion(center:.init(latitude:place.lat,longitude:place.lon),latitudinalMeters:750,longitudinalMeters:750))
    }
    var body:some View {
        NavigationStack {
            VStack(alignment:.leading,spacing:16){
                if place.city != nil {
                    Picker("预览地图",selection:$useApple){
                        Text("离线路网").tag(false)
                        Text("苹果地图").tag(true)
                    }.pickerStyle(.segmented)
                }
                Group{
                    if let city=place.city,!useApple {
                        OfflinePin(place:place,city:city)
                    }else{
                        Map(coordinateRegion:$region,annotationItems:[place]){p in
                            MapMarker(coordinate:.init(latitude:p.lat,longitude:p.lon),tint:.orange)
                        }
                    }
                }.frame(minHeight:160,maxHeight:320).clipShape(RoundedRectangle(cornerRadius:18))
                Text(place.name).font(.title2.bold())
                if !place.detail.isEmpty {Text(place.detail).foregroundStyle(.secondary).lineLimit(2)}
                Text(String(format:"%.6f, %.6f",place.lat,place.lon)).font(.footnote.monospacedDigit())
                if let city=place.city {
                    Button("设为终点 · "+city.rawValue){dismiss();accept()}.buttonStyle(.borderedProminent)
                } else {Text("超出已安装的离线路网范围").foregroundStyle(.orange)}
                Spacer()
            }.padding().navigationTitle("确认地点").navigationBarTitleDisplayMode(.inline)
            .toolbar{Button("取消"){dismiss()}}
        }.tint(.mint)
    }
}
#endif

#if os(iOS)
struct PlaceSearch:View {
    let city:RideCity
    let accept:(MapPlace)->Void
    @ObservedObject var link:Bridge
    @State private var input=""
    @State private var message=""
    @State private var results=[MapPlace]()
    @State private var preview:MapPlace?
    @State private var job:Task<Void,Never>?
    @FocusState.Binding var focused:Bool
    private func receive(){
        guard !link.importText.isEmpty else{return}
        input=link.importText;link.importText=""
        search()
    }
    @MainActor private func search(online:Bool=false){
        focused=false;job?.cancel();results=[];message=""
        let parsed=MapPlace.parse(input)
        if case .point(let p)=parsed {preview=p;return}
        if case .invalid=parsed {message="请粘贴苹果地图的地点链接，或输入地点名。仅含视图中心的链接不能确定终点。";return}
        let selected=city
        job=Task {
            var query=""
            var resolved=parsed
            if case .short(let url)=parsed {
                message="正在展开苹果地图短链接…"
                resolved=(try? await AppleMapRedirect.resolve(url)) ?? .invalid
                guard !Task.isCancelled else{return}
            }
            switch resolved {
            case .point(let p):preview=p;message="";return
            case .query(let text):query=text
            case .identifier(let id,let name):
                if #available(iOS 18.0,*),let key=MKMapItem.Identifier(rawValue:id){
                    message="正在向苹果地图查询地点…"
                    if let item=try? await MKMapItemRequest(mapItemIdentifier:key).mapItem,!Task.isCancelled {
                        preview=convert(item);message="";return
                    }
                }
                guard !Task.isCancelled else{return}
                if name=="地图选点" {message="无法解析地点编号，请在苹果地图长按落针后分享。";return}
                query=name
            default:message="短链接无法展开，请联网重试，或通过快捷指令直接分享地点。";return
            }
            if online {
                let req=MKLocalSearch.Request()
                req.naturalLanguageQuery=query
                let center=CLLocationCoordinate2D(latitude:selected.lat,longitude:selected.lon)
                req.region=MKCoordinateRegion(center:center,latitudinalMeters:60000,longitudinalMeters:60000)
                message="正在搜索苹果地图…"
                do{
                    let response=try await MKLocalSearch(request:req).start()
                    guard !Task.isCancelled else{return}
                    var seen=Set<String>()
                    results=response.mapItems.map(convert).filter{$0.city != nil && seen.insert($0.id).inserted}
                    message=results.isEmpty ? "离线地区内没有匹配地点，请试试落针分享。":"苹果地图 · 选择具体地点"
                }catch{if !Task.isCancelled {message="苹果地图搜索失败，请检查网络或使用离线地图选点。"}}
            }else{
                message="正在查找离线地标与道路…"
                let text=query
                let hits=await Task.detached(priority:.userInitiated){selected.offline(text)}.value
                guard !Task.isCancelled else{return}
                results=hits
                message=hits.isEmpty ? "本地没有匹配项。可联网搜索苹果地图，或去地图页移动中心点。":"离线结果 · 选择地点核对位置"
            }
        }
    }
    private func convert(_ item:MKMapItem)->MapPlace {
        let c=item.placemark.coordinate
        return MapPlace(name:item.name ?? "地图选点",lat:c.latitude,lon:c.longitude,detail:item.placemark.title ?? "")
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                TextField("地点、道路或苹果地图链接",text:$input)
                    .textFieldStyle(.roundedBorder).focused($focused).submitLabel(.search).onSubmit{search()}
                PasteButton(supportedContentTypes:[.url,.plainText]){providers in
                    guard let provider=providers.first else{return}
                    if provider.canLoadObject(ofClass:NSURL.self){
                        provider.loadObject(ofClass:NSURL.self){item,_ in
                            guard let url=item as? URL else{return}
                            DispatchQueue.main.async{input=url.absoluteString;search()}
                        }
                    }else{
                        provider.loadObject(ofClass:NSString.self){item,_ in
                            guard let text=item as? String else{return}
                            DispatchQueue.main.async{input=text;search()}
                        }
                    }
                }.labelStyle(.iconOnly)
            }
            HStack{
                Button("离线查找 / 导入"){search()}
                Spacer()
                Button("苹果地图搜索"){search(online:true)}
            }.buttonStyle(.bordered).disabled(input.isEmpty)
            DisclosureGroup("从苹果地图分享地点"){
                Text("在快捷指令中添加「用 EdgeRide 规划到这里」，将地点设为快捷指令输入，并打开「在共享表单中显示」。也可以在苹果地图复制地点链接，再点上方粘贴。")
                Text("离线查找包含本市地标和道路。苹果地图搜索、短链接、地点编号解析和底图预览可能需要联网。")
            }.font(.footnote).foregroundStyle(.secondary)
            if !message.isEmpty {Text(message).font(.footnote).foregroundStyle(.secondary)}
            ForEach(results){p in
                Button{preview=p}label:{
                    HStack{
                        VStack(alignment:.leading){Text(p.name);Text(p.detail).font(.caption).foregroundStyle(.secondary)}
                        Spacer();Image(systemName:"chevron.right")
                    }
                }
            }
        }
        .sheet(item:$preview){p in PlacePreview(place:p){accept(p);results=[];message="";input=""}}
        .onAppear{receive()}
        .onChange(of:link.importText){_ in receive()}
        .onChange(of:city){_ in job?.cancel();results=[];message=""}
        .onChange(of:input){_ in if focused{job?.cancel();results=[];message=""}}
        .onDisappear{job?.cancel()}
    }
}
#endif
