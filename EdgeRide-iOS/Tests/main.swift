import Foundation
let data = Packet.fix(time: 1800000000, latitude: 31.224, longitude: 121.46, accuracy: 5, speed: 6, course: 90, altitude: 24)!
let hex = data.map { String(format: "%02x", $0) }.joined()
precondition(hex == "470500d2496b80679c1240536548580228231800")
precondition(Packet.fix(time: 1800000000, latitude: 0, longitude: 0, accuracy: 50.01, speed: 0, course: -1, altitude: nil) == nil)
print("PASS G1 Swift", hex)

let stamp = Date(timeIntervalSince1970: 1800000000.125)
let clock = Packet.clock(stamp, zone: TimeZone(secondsFromGMT: 28800)!)
precondition(clock == Data([84,49,0,210,73,107,125,0,224,1]))
precondition(Packet.clock(stamp, zone: TimeZone(secondsFromGMT: -18000)!).suffix(2) == Data([212,254]))
print("PASS clock")

assert(OriginQuality.evaluate(age:8,accuracy:40) == .automatic)
assert(OriginQuality.evaluate(age:20,accuracy:10) == .confirm)
assert(OriginQuality.evaluate(age:5,accuracy:120) == .confirm)
assert(OriginQuality.evaluate(age:61,accuracy:10) == .unusable)
assert(OriginQuality.evaluate(age:0,accuracy:-1) == .unusable)
assert(OriginQuality.evaluate(age:1,accuracy:1001) == .unusable)
print("PASS origin quality")
for metres in [25.0,26,49.9,50] {
    let point=Packet.fix(time:1800000000,latitude:22.2,longitude:113.5,accuracy:metres,speed:-1,course:-1,altitude:nil)
    precondition(point?[1] == UInt8(ceil(metres)))
}
print("PASS BLE 50m")
for (age, expected) in [(0.0,MarkerPhase.current),(4.99,.current),(5,.fading),(10,.fading),(19.99,.fading),(20,.stale),(600,.stale)] {
    precondition(MarkerPhase.at(age:age) == expected)
}
print("PASS marker")
var probe=GPSProbe()
let begin=probe.started
for i in 0..<15 {probe.receive(begin,55,now:begin.addingTimeInterval(Double(i)));probe.drop("精度")}
precondition(probe.raw==15 && probe.callbacks.count==10 && probe.drops["精度"]==15)
probe.esp=[5,3,0,1,0,1,5000,4]
precondition(probe.reject=="时间戳 1 · 位置跳变 1")
print("PASS GPS diagnostics")
var retry=FixRetry(anchor:0)
precondition(!retry.due(now:2.99,interval:3))
precondition(retry.due(now:3,interval:3))
precondition(!retry.due(now:6,interval:3))
retry.pendingSince=nil
retry.anchor=6.5
precondition(!retry.due(now:9,interval:3))
precondition(retry.due(now:9,interval:2))
precondition(!retry.due(now:20.99,interval:2))
precondition(retry.due(now:21,interval:2))
print("PASS active retry")
let segment=ProbeSegment(start:begin,sent:12)
precondition(segment.rate(total:12,now:begin)==0)
precondition(segment.rate(total:24,now:begin.addingTimeInterval(60))==0.2)
var fast=FixRetry(anchor:0)
precondition(!fast.due(now:0.99,interval:1))
precondition(fast.due(now:1,interval:1))
precondition(!fast.due(now:2,interval:1))
print("PASS segment and 1s retry")
