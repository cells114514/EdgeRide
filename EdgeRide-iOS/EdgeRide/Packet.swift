import Foundation

enum Packet {
    // T1, UTC seconds, milliseconds, signed offset in minutes. Little endian.
    static func clock(_ date: Date = Date(), zone: TimeZone = .current) -> Data {
        let ms = Int64(date.timeIntervalSince1970 * 1000)
        var data = Data("T1".utf8)
        func append<T: FixedWidthInteger>(_ n: T) {
            var le = n.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        append(UInt32(clamping: ms / 1000))
        append(UInt16(clamping: ms % 1000))
        append(Int16(zone.secondsFromGMT(for: date) / 60))
        return data
    }

    // One ATT write at the default 23-byte MTU. Never encode an unavailable value as zero.
    static func fix(time: Double, latitude: Double, longitude: Double, accuracy: Double,
                    speed: Double, course: Double, altitude: Double?) -> Data? {
        guard (1700000000..<2147483647).contains(time),
              (-90...90).contains(latitude), (-180...180).contains(longitude),
              accuracy >= 0, accuracy <= 50, speed <= 40 else { return nil }
        var data = Data([0x47, UInt8(max(1, ceil(accuracy)))])
        func put<T: FixedWidthInteger>(_ value: T) {
            var x = value.littleEndian
            withUnsafeBytes(of: &x) { data.append(contentsOf: $0) }
        }
        put(UInt32(time))
        put(Int32((latitude * 1e7).rounded()))
        put(Int32((longitude * 1e7).rounded()))
        put(speed >= 0 ? UInt16((speed * 100).rounded()) : UInt16.max)
        put(course >= 0 && course < 360 ? UInt16((course * 100).rounded()) % 36000 : UInt16.max)
        if let z = altitude, (-32767...32767).contains(z) {
            put(Int16(z.rounded()))
        } else { put(Int16.min) }
        return data
    }
}

enum OriginQuality {
    case automatic, confirm, unusable
    static func evaluate(age:Double, accuracy:Double)->Self {
        guard (-3...60).contains(age), (0...1000).contains(accuracy) else{return .unusable}
        return age<=15 && accuracy<=50 ? .automatic : .confirm
    }
}

enum MarkerPhase {
    case current, fading, stale
    static func at(age:TimeInterval)->Self {
        age >= 20 ? .stale : age >= 5 ? .fading : .current
    }
}

struct FixRetry {
    var anchor:TimeInterval
    var pendingSince:TimeInterval?
    mutating func due(now:TimeInterval,interval:Int)->Bool {
        guard now-anchor >= Double(interval) else{return false}
        if let pendingSince, now-pendingSince < 12 {return false}
        anchor=now;pendingSince=now
        return true
    }
}

struct GPSProbe {
    var requests=0,replies=0,acceptedReplies=0,retryErrors=0,timeouts=0
    var started=Date()
    var callbacks=[Date](),writes=[Date]()
    var raw=0, sent=0,ack=0,errors=0
    var measured:Date?,accuracy:Double?,lastCallback:Date?
    var drops=[String:Int]()
    var last="等待系统定位"
    var esp=[Int]()
    var sampled:Date?
    var maxGap=0.0
    mutating func drop(_ reason:String){
        drops[reason,default:0]+=1
        last=reason
    }
    mutating func receive(_ date:Date,_ metres:Double,now:Date=Date()){
        if let previous=lastCallback {maxGap=max(maxGap,now.timeIntervalSince(previous))}
        lastCallback=now;raw+=1;measured=date;accuracy=metres
        callbacks=callbacks.filter{now.timeIntervalSince($0)<10}+[now]
    }
    mutating func write(_ now:Date=Date()){
        sent+=1;writes=writes.filter{now.timeIntervalSince($0)<10}+[now]
    }
    func rate(_ events:[Date],_ now:Date)->String {
        let n=events.filter{now.timeIntervalSince($0)<10}.count
        return String(format:"%.2f Hz",Double(n)/min(10,max(1,now.timeIntervalSince(started))))
    }
    func age(_ date:Date?,_ now:Date)->String{
        guard let date else{return "—"}
        return String(format:"%.1f 秒",max(0,now.timeIntervalSince(date)))
    }
    var reasons:String {drops.keys.sorted().map{"\($0) \(drops[$0]!)"}.joined(separator:" · ")}
    var reject:String {
        guard esp.count==8 else{return "—"}
        let names=["格式或精度","时间戳","字段异常","位置跳变"]
        return names.indices.filter{esp[$0+2]>0}.map{"\(names[$0]) \(esp[$0+2])"}.joined(separator:" · ")
    }
}

struct ProbeSegment {
    var start=Date()
    var sent=0
    func rate(total:Int,now:Date)->Double {
        Double(max(0,total-sent))/max(1,now.timeIntervalSince(start))
    }
}
