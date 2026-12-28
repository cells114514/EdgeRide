import Foundation
import CoreBluetooth
import CoreLocation
import Combine

final class Bridge: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate, CLLocationManagerDelegate {
    @Published var message = "打开码表，点击搜索"
    @Published var devices: [CBPeripheral] = []
    @Published var ready = false
    @Published var sharing = false
    @Published var recording = false
    @Published var flags = 0
    @Published var speed = "—"
    @Published var detail = "尚未共享位置"
    @Published var count = 0
    @Published var selected = false
    private let service = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    private let input = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
    private let status = CBUUID(string: "6E400004-B5A3-F393-E0A9-E50E24DCCA9E")
    private let location = CLLocationManager()
    private var radio: CBCentralManager!
    private var peer: CBPeripheral?
    private var rx: CBCharacteristic?
    private var state: CBCharacteristic?
    private var wantsScan = false
    private let savedKey = "lastVerifiedEdgeBoard"
    private var remembered: UUID? {
        UserDefaults.standard.string(forKey:savedKey).flatMap(UUID.init(uuidString:))
    }
    private var autoResume = true
    private var deadline: DispatchWorkItem?
    private var lastTime: UInt32 = 0
    @Published private(set) var brightness = 25
    @Published private(set) var autoDim = true
    @Published private(set) var hasLight = false
    private var pendingLight: Data?
    private var writingLight = false
    private var lightRefresh: DispatchWorkItem?
    @Published var importText=""
    @Published var navMessage=""
    @Published var transferring=false
    @Published var probe=GPSProbe()
    private var trace=[String]()
    private var lastTrace=Date.distantPast
    private let logQueue=DispatchQueue(label:"local.gps.diagnostics",qos:.utility)
    // Only timing, counters and horizontal error. Never persist coordinates.
    private func snapshot(){
        let now=Date()
        guard sharing,now.timeIntervalSince(lastTrace)>=1,
              let url=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first?.appendingPathComponent("gps-probe.txt") else{return}
        lastTrace=now
        let d=probe
        let line=String(format:"t=%.1f raw=%d accuracy=%.1f gapMax=%.1f sent=%d ack=%d errors=%d",now.timeIntervalSince(d.started),d.raw,d.accuracy ?? -1,d.maxGap,d.sent,d.ack,d.errors)
        let extra=" enabled=\(retryEnabled ? 1 : 0) segmentStart=\(segment.start.timeIntervalSince(d.started)) segmentSent=\(d.sent-segment.sent) interval=\(retrySeconds) requests=\(d.requests) replies=\(d.replies) accepted=\(d.acceptedReplies) retryErrors=\(d.retryErrors) timeouts=\(d.timeouts)"
        trace.append(line+extra+" age="+d.age(d.measured,now)+" drops="+d.reasons+" esp=\(d.esp)")
        if trace.count>600 {trace.removeFirst()}
        let data=Data(trace.joined(separator:"\n").utf8)
        logQueue.async {try? data.write(to:url,options:.atomic)}
    }
    @Published var metrics:[Int]=[]
    var enhanced:Bool { metrics.count==16 }
    func metric(_ i:Int)->Int { enhanced ? metrics[i] : 0 }
    @Published var lastLocation:CLLocation?
    var canRoute:Bool { ready && flags & 8192 != 0 && flags & 16 == 0 }
    @Published var supportsNames=false
    @Published private(set) var boardCity:RideCity?
    @Published private(set) var maxSlot = 0
    var localRoads:Bool {boardCity != nil}
    func canSend(_ city:RideCity)->Bool {supportsNames && (city.slot>=0 && city.slot<=maxSlot)}
    private var transferStarted=Date.distantPast
    private var wireBytes=0
    func wirePacket(_ data:Data)->Data {boardCity != nil && boardCity == MapTransfer.region(data) ? MapTransfer.compact(data):data}
    func packetSize(_ data:Data)->String {
        let n=wirePacket(data).count
        return n<1024 ? String(n)+" B":String(format:"%.1f KB",Double(n)/1024)
    }
    @Published var autoRoute=UserDefaults.standard.object(forKey:"autoRoute") as? Bool ?? true {
        didSet {UserDefaults.standard.set(autoRoute,forKey:"autoRoute");deviation=Deviation();job=UUID()}
    }
    struct Trip {
        let city:RideCity, path:RidePath, destination:Stop, mode:RideMode, stamp:Int, packet:Data
    }
    @Published private(set) var activeTrip:Trip?
    private var pendingTrip:Trip?
    private var deviation=Deviation()
    private var nextPlan=Date.distantPast
    private var job=UUID()
    private func checkDeviation(_ fix:CLLocation){
        guard autoRoute,supportsNames,canRoute,!transferring,let trip=activeTrip,
              flags>>14==trip.stamp,metric(9)==0,metric(13)==1,Date()>=nextPlan else{
            deviation=Deviation();return
        }
        guard trip.city.contains(fix.coordinate.latitude,fix.coordinate.longitude) else{return}
        let here=trip.city.point(fix.coordinate.latitude,fix.coordinate.longitude)
        let end=trip.destination.point
        guard here.distance(end)>max(50,Double(trip.path.endGap)+20),
              deviation.confirm(distance:trip.path.separation(from:here),accuracy:fix.horizontalAccuracy,time:fix.timestamp.timeIntervalSince1970) else{return}
        let id=UUID(),heading=fix.speed>=1.5 ? fix.course:nil
        job=id;nextPlan=Date().addingTimeInterval(45)
        navMessage="已确认偏航，正在重新规划至"+trip.destination.name
        LocalRouter.queue.async{
            let graph=trip.city.graph
            let route=graph.flatMap { g in
                LocalRouter.plan(g,here,end,heading:heading)
            }
            let packet=route.flatMap{graph?.package($0,reroute:true)}
            DispatchQueue.main.async{[weak self] in
                guard let self,self.job==id else{return}
                guard self.autoRoute,self.sharing,self.canRoute,!self.transferring,
                      self.flags>>14==trip.stamp,self.metric(13)==1,
                      let latest=self.lastLocation,abs(latest.timestamp.timeIntervalSinceNow)<5,
                      latest.distance(from:fix)<60 else{self.navMessage="已保留原路线";return}
                guard let route,let packet,route.startGap<=60,route.endGap<=max(50,trip.path.endGap+15),!route.detour else{
                    self.navMessage="新路线不连通、缺口过大或明显绕行，保留原路线";return
                }
                self.sendRoute(packet,path:route,destination:trip.destination,mode:trip.mode)
            }
        }
    }
    private var upload=Data()
    private var offset=0, sequence=0, expected=0
    private var navWrite=false
    private var transferID=UUID()
    private func endTransfer(){
        pendingTrip=nil;transferID=UUID();upload=Data();transferring=false;offset=0;sequence=0;expected=0
    }
    func sendRoute(_ data:Data,path:RidePath,destination:Stop,mode:RideMode){
        guard canRoute,!transferring,data.count>12, data.count<=250000 else{return}
        guard let city=MapTransfer.region(data) else{return}
        guard canSend(city) else{return}
        endTransfer()
        let wire=wirePacket(data)
        transferStarted=Date();wireBytes=wire.count
        let hash=(0..<4).reduce(0){$0 | (Int(wire[8+$1]) << (8*$1))}
        job=UUID();deviation=Deviation()
        expected=hash%65534+1
        pendingTrip=Trip(city:city,path:path,destination:destination,mode:mode,stamp:expected,packet:data)
        upload=wire;transferring=true;navMessage="正在传输路线…";pump()
    }
    func cancelRoute(){
        job=UUID();activeTrip=nil
        endTransfer()
        commands.append("CANCEL_NAV")
        navMessage="已请求结束导航";pump()
    }
    private func nextFrame(_ p:CBPeripheral)->Data{
        let size=min(180,p.maximumWriteValueLength(for:.withResponse))-4
        let last=min(upload.count,offset+size)
        let mode:UInt8=offset==0 ? 0 : 1
        var frame=Data([165,offset==upload.count ? 2 : mode,UInt8(truncatingIfNeeded:sequence),UInt8(truncatingIfNeeded:sequence>>8)])
        frame.append(upload[offset..<last])
        offset=last;sequence+=1
        if frame.count==4{upload=Data()}
        return frame
    }
    private var clockPending = false
    private var busy = false
    private var sendingFix = false
    private var commands: [String] = []
    private var pending: (Data, Date)?
    private var started = false
    @Published var retryEnabled=UserDefaults.standard.bool(forKey:"gpsRetryEnabled") {
        didSet {
            UserDefaults.standard.set(retryEnabled,forKey:"gpsRetryEnabled")
            if oldValue != retryEnabled {configureRetry()}
        }
    }
    @Published var retrySeconds:Int = {
        let n=UserDefaults.standard.integer(forKey:"gpsRetrySeconds")
        return (1...30).contains(n) ? n : 3
    }() {
        didSet {
            UserDefaults.standard.set(retrySeconds,forKey:"gpsRetrySeconds")
            if retryEnabled && oldValue != retrySeconds {configureRetry()}
        }
    }
    private var retry=FixRetry(anchor:0)
    private var watchdog:Timer?
    private var oneShot:CLLocationManager?
    private func cancelOneShot(){
        oneShot?.delegate=nil
        oneShot?.stopUpdatingLocation()
        oneShot=nil
    }
    private(set) var segment=ProbeSegment()
    private func configureRetry(){
        watchdog?.invalidate();watchdog=nil
        cancelOneShot()
        guard started,sharing else{return}
        segment=ProbeSegment(sent:probe.sent)
        lastTrace = .distantPast
        snapshot()
        guard retryEnabled else{return}
        retry=FixRetry(anchor:ProcessInfo.processInfo.systemUptime)
        let timer=Timer(timeInterval:0.2,repeats:true){[weak self] _ in self?.checkFix()}
        watchdog=timer
        RunLoop.main.add(timer,forMode:.common)
    }
    private func checkFix(){
        guard retryEnabled,started,sharing,ready,retry.due(now:ProcessInfo.processInfo.systemUptime,interval:retrySeconds) else{return}
        if oneShot != nil {probe.timeouts+=1;cancelOneShot()}
        let request=CLLocationManager()
        oneShot=request
        request.desiredAccuracy=kCLLocationAccuracyBestForNavigation
        request.activityType = .fitness
        request.delegate=self
        probe.requests+=1
        request.requestLocation()
    }

    override init() {
        super.init()
        location.delegate = self
        location.activityType = .fitness
        location.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        location.distanceFilter = kCLDistanceFilterNone
        location.pausesLocationUpdatesAutomatically = false
        location.showsBackgroundLocationIndicator = true
        radio = CBCentralManager(delegate: self, queue: .main)
    }

    // ANCS can keep the system connection alive after our process exits.
    // Connected peripherals may never appear in an advertising scan.
    func resumeBluetooth() {
        guard radio.state == .poweredOn else { return }
        if let p = peer {
            if p.state == .disconnected { clearLink(); beginConnection(p) }
            else if ready && !transferring { refresh() }
            return
        }
        guard autoResume || wantsScan else { return }
        let connected = radio.retrieveConnectedPeripherals(withServices:[service])
        devices = connected
        if autoResume, let id = remembered {
            if let p = connected.first(where: { $0.identifier == id }) {
                connect(p)
                return
            }
            wantsScan = true
        }
        if !connected.isEmpty { message = "发现系统已连接的设备，请选择自己的码表" }
        else if wantsScan { message = "正在搜索附近的码表" }
        if wantsScan {
            radio.stopScan()
            radio.scanForPeripherals(withServices:[service])
        }
    }

    func scan() {
        guard peer == nil else { return }
        wantsScan = true
        guard radio.state == .poweredOn else { message = "请允许蓝牙访问并打开蓝牙"; return }
        resumeBluetooth()
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            resumeBluetooth()
        } else {
            wantsScan = wantsScan || peer != nil
            peer?.delegate = nil
            peer = nil
            selected = false
            devices.removeAll()
            clearLink()
            message = "蓝牙不可用，请检查权限和开关"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard wantsScan, peer == nil else { return }
        if autoResume && peripheral.identifier == remembered { connect(peripheral); return }
        if !devices.contains(where: { $0.identifier == peripheral.identifier }) { devices.append(peripheral) }
    }

    func connect(_ p: CBPeripheral) {
        guard peer == nil, radio.state == .poweredOn else { return }
        wantsScan = false
        radio.stopScan()
        peer = p
        selected = true
        devices.removeAll()
        beginConnection(p)
    }

    private func beginConnection(_ p: CBPeripheral) {
        message = p.identifier == remembered ? "正在恢复码表连接" : "连接中，请核对码表上的配对码"
        deadline?.cancel()
        let timeout = DispatchWorkItem { [weak self, weak p] in
            guard let self, let p, self.peer === p, !self.ready else { return }
            self.disconnect()
            self.scan()
            self.message = "连接超时，请重新选择码表"
        }
        deadline = timeout
        DispatchQueue.main.asyncAfter(deadline:.now() + (p.identifier == remembered ? 15 : 60), execute:timeout)
        radio.connect(p)
    }

    private func clearLink() {
        deadline?.cancel(); deadline = nil
        if transferring {navMessage="连接已断开，请重新发送"}
        endTransfer();navWrite=false
        job=UUID();boardCity=nil;maxSlot = 0;supportsNames=false;activeTrip=nil;probe.esp=[];metrics=[];ready = false
        rx = nil
        state = nil
        busy = false
        clockPending = false
        lightRefresh?.cancel()
        lightRefresh = nil
        hasLight = false
        pendingLight = nil
        writingLight = false
        pending = nil
        commands.removeAll()
        flags = 0
        recording = false
        speed = "—"
        detail = sharing ? "等待蓝牙重连" : "尚未共享位置"
    }

    func disconnect() {
        autoResume = false
        wantsScan = false
        radio.stopScan()
        stopLocation()
        let old = peer
        old?.delegate = nil
        peer = nil
        selected = false
        clearLink()
        if let p = old { radio.cancelPeripheralConnection(p) }
        message = "已断开，码表上的骑行不会自动结束"
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === peer else { central.cancelPeripheralConnection(peripheral); return }
        peripheral.delegate = self
        peripheral.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === peer else { return }
        disconnect()
        message = "连接失败，请重新搜索"
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === peer else { return }
        clearLink()
        message = "连接中断，正在重连"
        if central.state == .poweredOn { beginConnection(peripheral) }
    }

    private func fail(_ error: Error?) {
        disconnect()
        message = error?.localizedDescription ?? "协议不匹配，请确认已安装手机定位版固件"
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard p === peer else { return }
        guard error == nil, let svc = p.services?.first(where: { $0.uuid == service }) else { fail(error); return }
        p.discoverCharacteristics([input, status], for: svc)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor svc: CBService, error: Error?) {
        guard p === peer else { return }
        rx = svc.characteristics?.first(where: { $0.uuid == input })
        state = svc.characteristics?.first(where: { $0.uuid == status })
        guard error == nil, let state, rx != nil else { fail(error); return }
        message = "若弹出配对提示，输入码表上的六位数字"
        p.readValue(for: state)
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard p === peer, c === state, c.uuid == status else { return }
        guard error == nil, let data = c.value, let line = String(data: data, encoding: .utf8),
              line.hasPrefix("G1:"), let value = line.dropFirst(3).split(separator:",").first.flatMap({Int($0)}) else { fail(error); return }
        let fields=line.split(separator:",").dropFirst().compactMap{Int($0)}
        if fields.count==16 || fields.count==24 || fields.count==25 {
            let base=Array(fields.prefix(16))
            if base != metrics {metrics=base}
            if fields.count>=24 {
                let capability=fields.count==25 ? fields.last ?? 0:0
                let multi=(1000...1128).contains(capability)
                maxSlot=multi ? 127:(17...19).contains(capability) ? 1:0
                boardCity=RideCity.region(multi ? capability-1000 : capability==18 ? 1 : [15,17].contains(capability) ? 0 : -1)
                supportsNames=multi || (15...19).contains(capability)
                probe.esp=Array(fields[16..<24]);probe.sampled=Date()
                snapshot()
            }
        }
        let percent = (value >> 6) & 127
        if (5...100).contains(percent), !writingLight, pendingLight == nil, lightRefresh == nil {
            brightness = percent
            autoDim = value & 32 != 0
            hasLight = true
        }
        if transferring && upload.isEmpty && !navWrite && value>>14==expected {
            activeTrip=pendingTrip
            navMessage=String(format:"码表已加载 · %d 字节 · %.1f 秒",wireBytes,Date().timeIntervalSince(transferStarted));endTransfer()
        }
        if let trip=activeTrip,trip.stamp != value>>14 {activeTrip=nil;job=UUID()}
        flags = value
        recording = value & 1 != 0
        if !ready {
            deadline?.cancel(); deadline = nil
            autoResume = true
            UserDefaults.standard.set(p.identifier.uuidString,forKey:savedKey)
            clockPending = true;commands.append("UI5");commands.append("UI9");commands.append("UI15");commands.append("UI17");commands.append("UI20") }
        ready = true
        message = value & 16 != 0 ? "码表处于模拟模式，请先退出模拟" : "已连接 EdgeESP"
        pump()
    }

    func refresh() {
        if ready, let state { peer?.readValue(for: state) }
    }

    func setLight(_ percent: Int, _ automatic: Bool) {
        guard ready, hasLight, (5...100).contains(percent) else { return }
        brightness = percent
        autoDim = automatic
        pendingLight = Data([66, UInt8(percent), automatic ? 1 : 0])
        pump()
    }

    func command(_ value: String) {
        guard ready else { return }
        commands.append(value)
        pump()
    }

    // Keep at most one unsent fix. Acknowledged writes never replay a recording command.
    private func pump() {
        guard ready, !busy, let p = peer, let rx else { return }
        let data: Data
        navWrite=false
        writingLight = false
        if clockPending {
            clockPending = false
            data = Packet.clock()
            sendingFix = false
        } else if !commands.isEmpty {
            let cmd=commands.removeFirst()
            data = cmd=="CANCEL_NAV" ? Data([165,3,0,0]) : Data(cmd.utf8)
            sendingFix = false
        } else if let light = pendingLight {
            data = light
            pendingLight = nil
            sendingFix = false
            writingLight = true
        } else if sharing, let item = pending {
            pending = nil
            guard abs(item.1.timeIntervalSinceNow) < 3 else {probe.drop("排队过期");pump();return }
            data = item.0
            probe.write();sendingFix = true
        } else if !upload.isEmpty {
            navWrite=true;sendingFix=false;data=nextFrame(p)
        } else { return }
        busy = true
        p.writeValue(data, for: rx, type: .withResponse)
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard p === peer else { return }
        busy = false
        if let error { fail(error); return }
        if navWrite {
            navWrite=false
            if transferring && upload.isEmpty {
                navMessage="等待码表校验…"
                let id=transferID
                for t in [0.5,1.5,3.0,6.0] {
                    DispatchQueue.main.asyncAfter(deadline:.now()+t){[weak self] in
                        guard let self, self.transferID==id else{return}
                        if t<6 {self.refresh()} else {self.endTransfer();self.navMessage="码表未确认，请重试"}
                    }
                }
            } else if transferring && sequence%8==0 {navMessage="发送路线  "+String(offset*100/upload.count)+"%"}
            pump();return
        }
        if sendingFix { count += 1;probe.ack+=1 }
        if writingLight {
            writingLight = false
            lightRefresh?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.lightRefresh = nil
                self?.refresh()
            }
            lightRefresh = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        } else if !sendingFix || count % 3 == 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refresh() }
        }
        pump()
    }

    func startLocation() {
        guard ready else { return }
        probe=GPSProbe();trace=[];lastTrace = .distantPast
        sharing = true
        authorize()
    }

    private func authorize() {
        guard sharing, !started else { return }
        switch location.authorizationStatus {
        case .notDetermined:
            location.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            started = true
            location.allowsBackgroundLocationUpdates = true
            location.startUpdatingLocation()
            configureRetry()
            detail = "等待精确定位，请到室外"
        default:
            stopLocation()
            detail = "请在设置中允许使用期间访问精确位置"
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager === location else{return}
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            stopLocation()
            detail = "定位权限不可用"
        } else { authorize() }
    }

    func stopLocation() {
        watchdog?.invalidate();watchdog=nil
        cancelOneShot()
        job=UUID();deviation=Deviation()
        lastLocation=nil
        sharing = false
        started = false
        pending = nil
        location.stopUpdatingLocation()
        location.allowsBackgroundLocationUpdates = false
        speed = "—"
        detail = "未共享位置"
        command("END")
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let requested=manager !== location
        if requested {
            guard manager === oneShot else{return}
            retry.pendingSince=nil
            cancelOneShot()
            probe.replies+=1
        }
        guard sharing,let f=locations.last else{return}
        probe.receive(f.timestamp,f.horizontalAccuracy)
        defer {snapshot()}
        guard ready else{probe.drop("蓝牙未就绪");return}
        let age=abs(f.timestamp.timeIntervalSinceNow)
        let t = f.timestamp.timeIntervalSince1970
        guard age < 3,
              let data = Packet.fix(time: t, latitude: f.coordinate.latitude, longitude: f.coordinate.longitude,
                                    accuracy: f.horizontalAccuracy, speed: f.speed, course: f.course,
                                    altitude: f.verticalAccuracy >= 0 ? f.altitude : nil) else {
            probe.drop(age>=3 ? "时间差≥3秒" : f.horizontalAccuracy<0 ? "精度无效" : f.horizontalAccuracy>50 ? "误差>50米" : "速度或字段异常")
            detail = "定位未通过共享筛选（误差 \(String(format:"%.0f",f.horizontalAccuracy)) 米，距今 \(String(format:"%.0f",-f.timestamp.timeIntervalSinceNow)) 秒），暂停发送"
            speed = "—"
            return
        }
        guard UInt32(t) > lastTime else {probe.drop("同秒或旧帧");return}
        if pending != nil {probe.drop("排队被替换")}
        if requested {probe.acceptedReplies+=1}
        retry.anchor=ProcessInfo.processInfo.systemUptime
        probe.last=requested ? "主动请求通过筛选" : "持续定位通过筛选"
        lastLocation=f
        checkDeviation(f)
        lastTime = UInt32(t)
        detail = "精度 ±\(Int(ceil(f.horizontalAccuracy))) 米" + (f.horizontalAccuracy > 25 ? " · 仅定位，不计 GPS 里程" : " · 仅通过蓝牙发送")
        speed = f.speed >= 0 ? String(format: "%.1f", f.speed * 3.6) : "—"
        pending = (data, f.timestamp)
        pump()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if manager !== location {
            guard manager === oneShot else{return}
            retry.pendingSince=nil
            cancelOneShot()
            probe.retryErrors+=1
            probe.last="主动请求失败 · "+error.localizedDescription
            return
        }
        speed = "—"
        probe.errors+=1;probe.last=error.localizedDescription
        detail = error.localizedDescription
    }
}

// Short-lived foreground lookup. Never feeds the BLE or ride recording queues.
final class RouteOrigin:NSObject,ObservableObject,CLLocationManagerDelegate {
    private let manager=CLLocationManager()
    @Published var status=""
    @Published var candidate:CLLocation?
    @Published var result:CLLocation?
    @Published var waiting=false
    private var timeout:DispatchWorkItem?
    override init(){
        super.init()
        manager.desiredAccuracy=kCLLocationAccuracyBestForNavigation
        manager.delegate=self
    }
    func cancel(){
        timeout?.cancel()
        manager.stopUpdatingLocation()
        waiting=false
        status="";candidate=nil;result=nil
    }
    func find(){
        cancel()
        waiting=true
        status="正在获取起点…"
        let task=DispatchWorkItem{[weak self] in
            guard let self,self.waiting else{return}
            self.manager.stopUpdatingLocation()
            self.waiting=false
            self.status="未获得精确起点。可重试、检查精确位置权限或改用地标起点。"
        }
        timeout=task
        DispatchQueue.main.asyncAfter(deadline:.now()+20,execute:task)
        if manager.authorizationStatus == .notDetermined {manager.requestWhenInUseAuthorization()}
        else {locationManagerDidChangeAuthorization(manager)}
    }
    func locationManagerDidChangeAuthorization(_ manager:CLLocationManager){
        guard waiting else{return}
        switch manager.authorizationStatus {
        case .authorizedAlways,.authorizedWhenInUse:
            manager.startUpdatingLocation()
            if let fix=manager.location {consider(fix)}
        case .notDetermined:status="请允许 EdgeRide 使用位置"
        default:cancel();status="无法访问位置，请检查系统定位服务及 EdgeRide 的定位权限。"
        }
    }
    func locationManager(_ manager:CLLocationManager,didUpdateLocations fixes:[CLLocation]){
        if let fix=fixes.last {consider(fix)}
    }
    func locationManager(_ manager:CLLocationManager,didFailWithError error:Error){
        guard waiting else{return}
        status="定位暂不可用，正在重试…"
        if (error as? CLError)?.code == .denied {cancel();status="请在设置中允许 EdgeRide 使用位置。"}
    }
    func consider(_ f:CLLocation,confirmed:Bool=false){
        guard (waiting || confirmed),CLLocationCoordinate2DIsValid(f.coordinate) else{return}
        let quality=OriginQuality.evaluate(age:-f.timestamp.timeIntervalSinceNow,accuracy:f.horizontalAccuracy)
        if quality == .unusable {
            if confirmed {find();return}
            status=manager.accuracyAuthorization == .reducedAccuracy ? "仅有大概位置，请在设置中打开精确位置。" : "位置过旧或误差过大，正在重新定位…"
        } else if quality == .confirm && !confirmed {
            candidate=f
            status="正在等待更准确的位置，使用估算起点可能选错道路。"
        } else {
            cancel()
            result=f
        }
    }
}
