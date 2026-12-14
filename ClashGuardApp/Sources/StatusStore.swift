import Darwin
import Foundation

struct StatusSnapshot: Decodable {
    struct Exit: Decodable {
        let ok: Bool
        let ip, city, region, country, org, timezone, checkedAt, error: String?
    }

    struct Clash: Decodable {
        let reachable: Bool
        let mode, globalNow, frontGroupNow, residentialNow, error: String?
        let tunEnabled: Bool?
        let frontDelayMs, residentialDelayMs: Int?
    }

    struct Watchdog: Decodable {
        let currentFailStreak: Int?
        let wrongProbes24H, recoveries24H: Int
        let lastProbeAt, lastRecoveryAt: String?
        let logTail: [String]
    }

    struct SystemChecks: Decodable {
        let routeInterfaceFor1111: String?
        let routeViaTun: Bool
        let systemDnsServers, en0GlobalIpv6: [String]
        let ipv6GlobalPresent: Bool
    }

    let generatedAt: String
    let expectedIp: String?
    let exit: Exit
    let clash: Clash
    let watchdog: Watchdog
    let system: SystemChecks
    let diagFiles: [String]
    let localFilesEnabled: Bool?
}

enum Health: Equatable {
    case unavailable, kernelUnavailable, exitFailed, unconfigured, mismatch, healthy

    var title: String {
        switch self {
        case .unavailable: "状态未获取"
        case .kernelUnavailable: "Clash 内核无响应"
        case .exitFailed: "出口探测失败"
        case .unconfigured: "未设期望出口"
        case .mismatch: "出口 IP 不一致"
        case .healthy: "出口正常"
        }
    }
}

private final class LocalSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

@MainActor
final class StatusStore: ObservableObject {
    @Published private(set) var snapshot: StatusSnapshot?
    @Published private(set) var errorMessage: String?
    @Published private(set) var refreshing = false
    @Published private(set) var expectedIP: String
    @Published private(set) var port: Int

    private let defaults = UserDefaults.standard
    private let session: URLSession
    private var child: Process?
    private var timer: Timer?
    private var refreshTask: Task<Void, Never>?

    init() {
        defaults.register(defaults: ["ServicePort": 8787])
        expectedIP = defaults.string(forKey: "ExpectedIP").flatMap(Self.normalizedIP) ?? ""
        let savedPort = defaults.integer(forKey: "ServicePort")
        port = (1...65535).contains(savedPort) ? savedPort : 8787

        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = ["HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0]
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 40
        config.timeoutIntervalForResource = 45
        config.waitsForConnectivity = false
        session = URLSession(configuration: config, delegate: LocalSessionDelegate(), delegateQueue: nil)
    }

    var health: Health {
        guard errorMessage == nil, let snapshot else { return .unavailable }
        guard snapshot.clash.reachable else { return .kernelUnavailable }
        guard snapshot.exit.ok, let ip = snapshot.exit.ip else { return .exitFailed }
        guard let matches = matchesExpected(ip) else { return .unconfigured }
        return matches ? .healthy : .mismatch
    }

    var comparisonIP: String? {
        Self.normalizedIP(expectedIP) ?? snapshot?.expectedIp
    }

    func matchesExpected(_ ip: String) -> Bool? {
        comparisonIP.map { Self.normalizedIP(ip) == $0 }
    }

    func start() {
        guard timer == nil else { return }
        refresh()
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        refreshTask?.cancel()
        refreshTask = nil
        stopChild()
    }

    func refresh(force: Bool = false) {
        guard !refreshing else { return }
        refreshing = true
        refreshTask = Task {
            do {
                let status = try await fetchStatusStartingServerIfNeeded(force: force)
                try Task.checkCancellation()
                snapshot = status
                errorMessage = nil
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
            refreshing = false
            refreshTask = nil
        }
    }

    func save(expectedIP input: String, port portInput: String) throws {
        let trimmedIP = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ip = trimmedIP.isEmpty ? "" : Self.normalizedIP(trimmedIP) else {
            throw ServiceError.invalidIP
        }
        guard let newPort = Int(portInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...65535).contains(newPort) else { throw ServiceError.invalidPort }
        guard ip != expectedIP || newPort != port else { return }

        refreshTask?.cancel()
        refreshTask = nil
        refreshing = false
        stopChild()
        snapshot = nil
        errorMessage = nil
        expectedIP = ip
        port = newPort
        defaults.set(ip, forKey: "ExpectedIP")
        defaults.set(newPort, forKey: "ServicePort")
        refresh()
    }

    func diagnostic(_ name: String) async throws -> String {
        guard name.hasPrefix("diag-"), name.hasSuffix(".txt"), !name.contains("/") else {
            throw ServiceError.invalidDiagnostic
        }
        let url = baseURL.appendingPathComponent("diag").appendingPathComponent(name)
        let data = try await get(url)
        return String(decoding: data, as: UTF8.self)
    }

    private var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

    private func fetchStatusStartingServerIfNeeded(force: Bool) async throws -> StatusSnapshot {
        do {
            return try await fetchStatus(force: force)
        } catch let error as URLError where error.code == .cannotConnectToHost {
            try Task.checkCancellation()
            if child?.isRunning != true { try startChild() }
            for _ in 0..<20 {
                try await Task.sleep(for: .milliseconds(150))
                do {
                    return try await fetchStatus(force: force)
                } catch let retry as URLError where retry.code == .cannotConnectToHost {
                    continue
                }
            }
            throw ServiceError.startFailed(port)
        }
    }

    private func fetchStatus(force: Bool) async throws -> StatusSnapshot {
        var url = baseURL.appendingPathComponent("api/status")
        if force { url.append(queryItems: [URLQueryItem(name: "refresh", value: "1")]) }
        let data = try await get(url)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(StatusSnapshot.self, from: data)
        } catch {
            throw ServiceError.invalidResponse(port)
        }
    }

    private func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw ServiceError.invalidResponse(port)
        }
        guard status == 200 else { throw ServiceError.http(status) }
        return data
    }

    private func startChild() throws {
        guard let server = Bundle.main.url(forResource: "server", withExtension: "py") else {
            throw ServiceError.missingResource
        }
        let process = Process()
        process.executableURL = try Self.pythonExecutable()
        process.arguments = ["-B", server.path]
        var environment = ProcessInfo.processInfo.environment
        environment["CLASHGUARD_PORT"] = String(port)
        environment["CLASHGUARD_EXPECTED_IP"] = expectedIP
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        child = process
    }

    private static func pythonExecutable() throws -> URL {
        let files = FileManager.default
        let environment = ProcessInfo.processInfo.environment
        if let override = environment["CLASHGUARD_PYTHON"], !override.isEmpty {
            guard override.hasPrefix("/"), files.isExecutableFile(atPath: override) else {
                throw ServiceError.missingPython
            }
            return URL(fileURLWithPath: override)
        }

        // The /usr/bin/python3 shim can trigger an installation dialog on a fresh Mac.
        let select = Process()
        let output = Pipe()
        select.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        select.arguments = ["--print-path"]
        select.standardOutput = output
        select.standardError = FileHandle.nullDevice
        var paths = ["/Library/Developer/CommandLineTools/usr/bin/python3"]
        if (try? select.run()) != nil {
            let data = output.fileHandleForReading.readDataToEndOfFile()
            select.waitUntilExit()
            if select.terminationStatus == 0 {
                let directory = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                paths.insert(directory + "/usr/bin/python3", at: 0)
            }
        }
        guard let python = paths.first(where: { files.isExecutableFile(atPath: $0) }) else {
            throw ServiceError.missingPython
        }
        return URL(fileURLWithPath: python)
    }

    private func stopChild() {
        guard let process = child else { return }
        child = nil
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }

    private static func normalizedIP(_ input: String) -> String? {
        guard !input.utf8.contains(0) else { return nil }
        var ipv4 = in_addr()
        var ipv6 = in6_addr()
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if inet_pton(AF_INET, input, &ipv4) == 1 {
            guard inet_ntop(AF_INET, &ipv4, &buffer, socklen_t(buffer.count)) != nil else { return nil }
        } else if inet_pton(AF_INET6, input, &ipv6) == 1 {
            guard inet_ntop(AF_INET6, &ipv6, &buffer, socklen_t(buffer.count)) != nil else { return nil }
        } else {
            return nil
        }
        return String(cString: buffer)
    }
}

private enum ServiceError: LocalizedError {
    case invalidIP, invalidPort, missingResource, missingPython, startFailed(Int), invalidResponse(Int), http(Int), invalidDiagnostic

    var errorDescription: String? {
        switch self {
        case .invalidIP: "请输入有效的 IPv4 或 IPv6 地址。"
        case .invalidPort: "请输入 1 至 65535 之间的端口。"
        case .missingResource: "App 缺少内置服务资源 server.py。"
        case .missingPython: "未找到 Python。请在终端运行 xcode-select --install，或先启动独立服务。"
        case .startFailed(let port): "内置服务无法在 127.0.0.1:\(port) 启动。请确认端口空闲且 Python 3.9+ 能正常运行。"
        case .invalidResponse(let port): "127.0.0.1:\(port) 的响应不符合 ClashGuard 状态格式。"
        case .http(let code): "本地服务返回 HTTP \(code)。"
        case .invalidDiagnostic: "诊断文件名无效。"
        }
    }
}
