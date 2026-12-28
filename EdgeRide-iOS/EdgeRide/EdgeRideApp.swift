import SwiftUI
import CoreBluetooth

@main
struct EdgeRideApp: App {
    @StateObject private var bridge = Bridge()
    var body: some Scene {
        WindowGroup { Dashboard(link: bridge).preferredColorScheme(.dark) }
    }
}

struct Dashboard: View {
    @ObservedObject var link: Bridge
    @Environment(\.scenePhase) var phase
    @State private var tab=0
    @AppStorage("pendingRidePlace") private var pending=""
    private func takePlace(){
        guard !pending.isEmpty else{return}
        link.importText=pending;pending="";tab=1
    }
    @State private var endRide=false
    private var hasFix:Bool {link.flags & 4 != 0}
    private var csc:Bool {link.flags & 8 != 0}
    private let timer=Timer.publish(every:1.5,on:.main,in:.common).autoconnect()
    private let pages=["骑行","统计","导航","定位","历史","设备设置","无线传输"]
    private let pageCommands=["SPEED","STATS","TRACK","FIX","HISTORY","DEVICE","LINK"]
    private var ride:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:18){
                    Button {tab=3} label:{
                        Label(link.ready ? link.message : "连接码表",systemImage:"antenna.radiowaves.left.and.right")
                    }
                    VStack(alignment:.leading,spacing:12){
                        HStack{
                            Text(csc ? "轮速计" : hasFix ? "iPhone GPS" : "等待测速")
                            Spacer()
                            Text(link.recording ? (link.metric(5)==1 ? "已暂停" : link.flags & 2 != 0 ? "记录 FIT":"记录至内存") : "未记录").foregroundStyle(.mint)
                        }
                        HStack(alignment:.lastTextBaseline){
                            Text(link.enhanced && (hasFix || csc) ? String(format:"%.1f",Double(link.metric(2))/10):link.speed)
                                .font(.system(size:72,weight:.bold,design:.rounded)).minimumScaleFactor(0.6)
                            Text("km/h").foregroundStyle(.mint)
                        }
                        Divider()
                        let t=link.metric(1)
                        LabeledContent("里程",value:link.enhanced ? String(format:"%.2f km",Double(link.metric(0))/1000):"—")
                        LabeledContent("移动时间",value:link.enhanced ? String(format:"%02d:%02d:%02d",t/3600,t/60%60,t%60):"—")
                        LabeledContent("平均速度",value:link.enhanced ? String(format:"%.1f km/h",Double(link.metric(3))/10):"—")
                    }.monospacedDigit().padding(20).background(.mint.opacity(0.09),in:RoundedRectangle(cornerRadius:22))
                    if link.ready {
                        LabeledContent("码表定位",value:hasFix ? "已收到":"无有效位置")
                        Text(link.detail).font(.footnote)
                        Button {
                            if link.sharing { link.stopLocation() } else { link.startLocation() }
                        } label: {
                            Label(link.sharing ? "停止共享位置" : "开始共享位置", systemImage: "location.fill")
                                .frame(maxWidth: .infinity).padding(.vertical, 6)
                        }.buttonStyle(.borderedProminent)
                        HStack {
                            if link.recording && link.enhanced {
                                Button(link.metric(5)==1 ? "继续":"暂停"){link.command(link.metric(5)==1 ? "RESUME":"PAUSE")}.buttonStyle(.borderedProminent)
                            }
                        Button(link.recording ? "结束骑行" : "开始骑行") {
                            if link.recording { endRide = true } else { link.command("START") }
                        }.buttonStyle(.bordered)
                        .disabled(!link.recording && (!(hasFix || csc) || link.flags & 16 != 0))
                        }.disabled(link.metric(9)==1)
                        Text("位置共享与骑行记录独立。锁屏前先开启共享，结束记录后再停止共享。").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("连接后可共享位置、控制记录和查看实时数据。")
                        Button("离线规划骑行路线"){tab=1}.buttonStyle(.bordered)
                    }
                }.padding()
            }.navigationTitle("骑行")
            .confirmationDialog("结束本次骑行？",isPresented:$endRide){
                Button("结束骑行",role:.destructive){link.command("STOP")}
            }
        }
    }
    private var device:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:18){
                    Label(link.message,systemImage:"bicycle")
                    if !link.selected {
                        Text("系统蓝牙已连接时也可在下方选择码表。首次验证后将自动重连。")
                            .foregroundStyle(.secondary)
                        Button("搜索附近的码表") { link.scan() }.buttonStyle(.borderedProminent)
                        ForEach(link.devices, id: \.identifier) { p in
                            Button { link.connect(p) } label: {
                                HStack {
                                    Image(systemName: "bicycle")
                                    Text(p.name ?? "EdgeESP")
                                    Spacer()
                                    Text(String(p.identifier.uuidString.prefix(6))).monospaced()
                                }
                            }.buttonStyle(.bordered)
                        }
                    }
                    GPSPanel(link:link)
                    if link.ready {
                        if link.enhanced {
                            LabeledContent("时间同步",value:link.metric(6)==1 ? "已同步":"等待同步")
                            LabeledContent("SD 卡",value:link.metric(7)==1 ? "已挂载 · \(link.metric(14)) 条记录":"未挂载")
                            LabeledContent("当前页面",value:pages.indices.contains(link.metric(4)) ? pages[link.metric(4)]:"—")
                        }
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:90))]){
                            ForEach(pages.indices,id:\.self){i in
                                Button(pages[i]){link.command(pageCommands[i])}
                                    .disabled(!link.enhanced && (i==1 || i>=4))
                            }
                        }.buttonStyle(.bordered)
                        if link.hasLight {DisplayControls(link:link)}
                    }
                    if link.selected {Button("断开连接",role:.destructive){link.disconnect()}}
                }.frame(maxWidth:.infinity,alignment:.leading).padding()
            }.navigationTitle("设备")
        }
    }
    var body:some View {
        TabView(selection:$tab){
            ride.tabItem{Label("骑行",systemImage:"bicycle")}.tag(0)
            NavigationLab(link:link).tabItem{Label("地图",systemImage:"map.fill")}.tag(1)
            RideHistory(link:link).tabItem{Label("记录",systemImage:"clock.arrow.circlepath")}.tag(2)
            device.tabItem{Label("设备",systemImage:"sensor.fill")}.tag(3)
        }.tint(.mint)
        .onReceive(timer){_ in if phase == .active && link.ready && !link.transferring {link.refresh()}}
        .onAppear{takePlace()}
        .onChange(of:pending){_ in takePlace()}
        .onChange(of:phase){if $0 == .active {link.resumeBluetooth();takePlace()}}
        .onOpenURL{url in
            guard url.scheme=="edgeride",url.host=="navigate",
                let text=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name=="text"})?.value,
                text.count<4096 else{return}
            link.importText=text;tab=1
        }
    }
}

private struct DisplayControls: View {
    @ObservedObject var link: Bridge
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("码表亮度") {
                Text("\(link.brightness)%").monospacedDigit().foregroundStyle(.mint)
            }
            Slider(value: Binding(get: { Double(link.brightness) },
                                  set: { link.setLight(Int($0.rounded()), link.autoDim) }),
                   in: 5...100, step: 1)
                .accessibilityLabel("码表亮度")
                .accessibilityValue("\(link.brightness)%")
            Toggle("自动调暗与熄屏", isOn: Binding(get: { link.autoDim },
                                             set: { link.setLight(link.brightness, $0) }))
            Text(link.autoDim ? "闲置 90 秒后调暗，5 分钟后熄屏。骑行记录期间保持设定亮度。" : "保持设定亮度，闲置时也不熄屏。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(20).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 20))
    }
}

private struct GPSPanel:View {
    @ObservedObject var link:Bridge
    var body:some View {
        TimelineView(.periodic(from:.now,by:1)){tick in
            let d=link.probe,now=tick.date
            VStack(alignment:.leading,spacing:9){
                Label("实时定位诊断",systemImage:"waveform.path.ecg").font(.headline).foregroundStyle(.mint)
                Group {
                    Toggle("主动定位请求",isOn:$link.retryEnabled)
                    Stepper("主动请求间隔  \(link.retrySeconds) 秒",value:$link.retrySeconds,in:1...30)
                    Text(link.retryEnabled ? "超过设定间隔未获得合格位置时补请求一次，等待返回期间不重复请求。" : "仅持续定位。可先选好间隔，再打开开关。").foregroundStyle(.secondary)
                    if link.sharing {
                        let part=link.segment
                        LabeledContent("本段发送",value:"\(d.sent-part.sent) 帧 · "+d.age(part.start,now))
                        LabeledContent("本段平均频率",value:String(format:"%.3f Hz",part.rate(total:d.sent,now:now)))
                    }
                    LabeledContent("主动请求 / 返回 / 通过",value:"\(d.requests) / \(d.replies) / \(d.acceptedReplies)")
                    LabeledContent("请求失败 / 超时",value:"\(d.retryErrors) / \(d.timeouts)")
                }
                Text(link.sharing ? "共享中 · 频率按最近 10 秒统计":"共享未开启 · 在骑行页开启后重新统计").foregroundStyle(.secondary)
                Group {
                    LabeledContent("全部定位回调",value:"\(d.rate(d.callbacks,now)) · \(d.raw) 次")
                    LabeledContent("原始水平精度",value:d.accuracy.map{$0<0 ? "无效" : String(format:"± %.1f 米",$0)} ?? "—")
                    LabeledContent("数据年龄",value:d.age(d.measured,now))
                    LabeledContent("距上次回调",value:d.age(d.lastCallback,now))
                    LabeledContent("最长回调间隔",value:String(format:"%.1f 秒",d.maxGap))
                    LabeledContent("最近结果",value:d.last)
                    LabeledContent("系统报错",value:"\(d.errors) 次")
                    Text("手机过滤 \(d.drops.values.reduce(0,+)) 帧  "+d.reasons).foregroundStyle(.orange)
                }
                Divider()
                LabeledContent("蓝牙写入",value:"\(d.rate(d.writes,now)) · \(d.sent) 帧")
                LabeledContent("写入已应答",value:"\(d.ack) 帧")
                if d.esp.count==8 {
                    LabeledContent("码表收到 / 采用",value:"\(d.esp[0]) / \(d.esp[1])")
                    LabeledContent("距有效定位",value:d.esp[6]<0 ? "暂无" : d.age(d.sampled?.addingTimeInterval(-Double(d.esp[6])/1000),now))
                    LabeledContent("码表拒收",value:d.reject.isEmpty ? "无":d.reject)
                    Text("码表统计在断连或停止共享后清零。").foregroundStyle(.secondary)
                } else {Text("等代码表诊断数据").foregroundStyle(.secondary)}
            }.font(.footnote).monospacedDigit().padding(16).background(.mint.opacity(0.07),in:RoundedRectangle(cornerRadius:18))
        }
    }
}
