import Foundation

struct RideArchive:Decodable {
    struct Item:Decodable,Identifiable {
        let n:String,s:Int
        var id:String {n}
        var stem:String {String(n.dropLast(4))}
        var format:String {String(n.suffix(3)).uppercased()}
        var valid:Bool {
            s>=0 && n.wholeMatch(of: #/([0-9]{8}_[0-9]{6}|ride_[0-9]{3})\.(fit|gpx)/#) != nil
        }
    }
    struct Ride:Identifiable {
        let id:String,files:[Item]
        var title:String {
            let parser=DateFormatter()
            parser.locale=Locale(identifier:"en_US_POSIX")
            parser.timeZone=TimeZone(secondsFromGMT:0)
            parser.dateFormat="yyyyMMdd_HHmmss"
            return parser.date(from:id)?.formatted(date:.abbreviated,time:.standard) ?? id
        }
    }
    let ticket:String
    let files:[Item]
    var rides:[Ride] {
        Dictionary(grouping:files,by:\.stem).map{Ride(id:$0.key,files:$0.value.sorted{$0.n<$1.n})}.sorted{$0.id>$1.id}
    }
    enum Failure:LocalizedError {
        case version, changed, invalid, tooMany, disconnected
        var errorDescription:String? {
            switch self {
            case .version:return "请确认连接了 EdgeESP 热点，并已更新码表记录管理固件。"
            case .changed:return "记录清单已变化或操作未全部完成，请重新读取核对。"
            case .invalid:return "文件不完整或格式异常，请重新读取。"
            case .tooMany:return "超过 4096 个文件，请使用读卡器分批整理。"
            case .disconnected:return "无法读取码表。请检查 SD 卡、EdgeESP 热点和本地网络权限。"
            }
        }
    }
    private static let session:URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.allowsCellularAccess=false
        config.timeoutIntervalForRequest=20
        config.urlCache=nil
        return URLSession(configuration:config)
    }()
    private static func request(_ path:String,confirm:String?=nil) async throws -> Data {
#if ARCHIVE_TEST && os(macOS)
        let url=URL(string:"http://127.0.0.1:"+CommandLine.arguments[1]+path)!
#else
        let url=URL(string:"http://192.168.4.1"+path)!
#endif
        var request=URLRequest(url:url)
        if let confirm {
            request.httpMethod="POST"
            request.setValue(confirm,forHTTPHeaderField:"X-EdgeRide-Confirm")
            request.httpBody=Data()
        }
        let (data,response)=try await session.data(for:request)
        guard let http=response as? HTTPURLResponse,http.url==url else{throw Failure.invalid}
        switch http.statusCode {
        case 200:return data
        case 404:throw Failure.version
        case 409:throw Failure.changed
        case 413:throw Failure.tooMany
        default:throw Failure.disconnected
        }
    }
    static func read() async throws -> Self {
        let data=try await request("/api/rides")
        let list=try JSONDecoder().decode(Self.self,from:data)
        guard list.ticket.count==32,list.ticket.allSatisfy({$0.isHexDigit}),
              list.files.allSatisfy(\.valid),Set(list.files.map(\.n)).count==list.files.count else{throw Failure.invalid}
        return list
    }
    func clear() async throws {
        let data=try await Self.request("/api/rides/clear",confirm:ticket)
        guard String(decoding:data,as:UTF8.self)==String(files.count) else{throw Failure.changed}
    }
    static func export(_ item:Item) async throws -> URL {
        guard item.valid else{throw Failure.invalid}
        let data=try await request("/dl?f="+item.n)
        guard data.count==item.s, item.format=="FIT" ? data.dropFirst(8).prefix(4)==Data(".FIT".utf8) :
                String(decoding:data.prefix(1024),as:UTF8.self).contains("<gpx") else{throw Failure.invalid}
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent("RideExports")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let url=dir.appendingPathComponent(item.n)
        try data.write(to:url,options:.atomic)
        return url
    }
}

#if os(iOS)
import SwiftUI
private struct ExportFile:Identifiable {let url:URL;var id:URL{url}}
private struct ShareRide:UIViewControllerRepresentable {
    let file:URL
    func makeUIViewController(context:Context)->UIActivityViewController {
        UIActivityViewController(activityItems:[file],applicationActivities:nil)
    }
    func updateUIViewController(_ controller:UIActivityViewController,context:Context){}
}
struct RideHistory:View {
    @ObservedObject var link:Bridge
    @State private var list:RideArchive?
    @State private var busy=false
    @State private var confirm=false
    @State private var message=""
    @State private var exportFile:ExportFile?
    private func run(_ work:@escaping @MainActor () async throws -> Void){
        guard !busy else{return}
        busy=true;message=""
        Task { @MainActor in
            defer{busy=false}
            do {try await work()}
            catch {message=(error as? RideArchive.Failure)?.errorDescription ?? RideArchive.Failure.disconnected.localizedDescription}
        }
    }
    var body:some View {
        NavigationStack {
            List {
                Section {
                    if link.ready {Button("在码表上显示 Wi-Fi 页"){link.command("LINK")}.disabled(link.recording)}
                    Text("结束记录后，在码表 Wi-Fi 页长按开启热点。用 iPhone 连接 EdgeESP，输入码表显示的密码，再回来读取。").font(.subheadline).foregroundStyle(.secondary)
                    Button {run{list=nil;list=try await RideArchive.read()}} label:{
                        HStack{Label(list==nil ? "读取 SD 卡记录":"刷新记录",systemImage:"arrow.clockwise");Spacer();if busy{ProgressView()}}
                    }.disabled(busy || link.recording)
                    if link.recording {Text("正在记录，请先结束骑行。")}
                    if !message.isEmpty {Text(message).font(.footnote)}
                } header:{Text("码表 Wi-Fi 传输")}
                if let list {
                    let rides=list.rides
                    Section {
                        if rides.isEmpty {Text("没有已完成的运动记录").foregroundStyle(.secondary)}
                        ForEach(rides){ride in
                            VStack(alignment:.leading,spacing:10){
                                Label(ride.title,systemImage:"bicycle").font(.headline)
                                HStack {
                                    ForEach(ride.files){file in
                                        Button {
                                            run{exportFile=ExportFile(url:try await RideArchive.export(file))}
                                        }label:{
                                            Label(file.format+" · "+ByteCountFormatter.string(fromByteCount:Int64(file.s),countStyle:.file),systemImage:"square.and.arrow.up")
                                        }.buttonStyle(.bordered).font(.caption).disabled(busy || link.recording)
                                    }
                                }
                            }.padding(.vertical,5)
                        }
                    } header:{Text("已完成 · "+String(rides.count)+" 次骑行")}
                    if !rides.isEmpty {
                        Section {
                            Button("清空 SD 卡运动记录",role:.destructive){confirm=true}.disabled(busy || link.recording)
                        } footer:{Text("只清除已完成的 FIT 和 GPX 文件。地图、导航路线和待恢复记录会保留。")}
                        .alert("永久删除这 \(rides.count) 次骑行？",isPresented:$confirm){
                            Button("取消",role:.cancel){}
                            Button("永久删除",role:.destructive){
                                guard !link.recording else{return}
                                run{
                                    self.list=nil
                                    try await list.clear()
                                    message="已删除 \(rides.count) 次骑行。"
                                    self.list=try await RideArchive.read()
                                }
                            }
                        } message:{Text("共 \(list.files.count) 个文件，删除后无法恢复。请先导出需要保留的记录。")}
                    }
                }
            }.navigationTitle("运动记录")
            .sheet(item:$exportFile){item in ShareRide(file:item.url).onDisappear{try? FileManager.default.removeItem(at:item.url)}}
        }
    }
}
#endif
