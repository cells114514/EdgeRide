import Foundation
@main struct Check {
    static func main() async throws {
        let list=try await RideArchive.read()
        precondition(list.rides.count==2 && list.files.count==3)
        for file in list.files {
            let url=try await RideArchive.export(file)
            let bytes=try Data(contentsOf:url)
            precondition(bytes.count==file.s && url.lastPathComponent==file.n)
            try FileManager.default.removeItem(at:url)
        }
        precondition(!RideArchive.Item(n:"../map.fit",s:42).valid)
        do {_ = try await RideArchive.export(.init(n:"ride_001.fit",s:1));fatalError()}
        catch RideArchive.Failure.invalid {}
        try await list.clear()
        do {try await list.clear();fatalError()} catch RideArchive.Failure.changed {}
        let empty=try await RideArchive.read()
        precondition(empty.files.isEmpty)
        print("PASS grouping, FIT/GPX exports, invalid data, confirmation, stale request and empty list")
    }
}
