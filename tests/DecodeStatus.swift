import Foundation

@main
enum DecodeStatus {
    static func main() throws {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let snapshot = try decoder.decode(StatusSnapshot.self, from: data)
        precondition(snapshot.expectedIp == nil)
        precondition(snapshot.localFilesEnabled == false)
        precondition(snapshot.clash.reachable)
        precondition(snapshot.clash.frontGroupNow == nil)
        precondition(snapshot.clash.residentialDelayMs == 42)
        precondition(snapshot.watchdog.wrongProbes24H == 0)
        precondition(snapshot.watchdog.recoveries24H == 0)
        precondition(snapshot.system.routeInterfaceFor1111 == "utun0")
        precondition(snapshot.system.systemDnsServers == ["192.0.2.53"])
        print("Swift decoded the offline status response")
    }
}
