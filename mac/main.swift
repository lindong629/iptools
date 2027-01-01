import Cocoa
import IOKit.pwr_mgt

/// 程序版本号；免密授权与版本绑定，换版本后需要重新授权
let AppVersion = "2.5"

// ==================== 数据模型 ====================

/// 一套 PAC 自动代理配置，可以预定义多套
struct PACProfile: Codable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var url: String
}

struct AppSettings: Codable {
    var pacEnabled: Bool = false
    var pacId: String = ""
    var sudoEnabled: Bool = false
    var sudoVersion: String = ""
    var wakeReapply: Bool = true

    init() {}
    init(pacEnabled: Bool, pacId: String, sudoEnabled: Bool = false, sudoVersion: String = "", wakeReapply: Bool = true) {
        self.pacEnabled = pacEnabled
        self.pacId = pacId
        self.sudoEnabled = sudoEnabled
        self.sudoVersion = sudoVersion
        self.wakeReapply = wakeReapply
    }

    enum CodingKeys: String, CodingKey { case pacEnabled, pacId, sudoEnabled, sudoVersion, wakeReapply }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pacEnabled = try c.decodeIfPresent(Bool.self, forKey: .pacEnabled) ?? false
        pacId = try c.decodeIfPresent(String.self, forKey: .pacId) ?? ""
        sudoEnabled = try c.decodeIfPresent(Bool.self, forKey: .sudoEnabled) ?? false
        sudoVersion = try c.decodeIfPresent(String.self, forKey: .sudoVersion) ?? ""
        wakeReapply = try c.decodeIfPresent(Bool.self, forKey: .wakeReapply) ?? true
    }
}

struct NetConfig: Codable {
    var id: String
    var name: String
    var mode: String
    var ip: String
    var mask: String
    var gateway: String
    var dns: [String]
    var searchDomains: [String]
    var pacId: String
    var pacEnabled: Bool

    init(id: String = UUID().uuidString,
         name: String,
         mode: String = "dhcp",
         ip: String = "",
         mask: String = "255.255.255.0",
         gateway: String = "",
         dns: [String] = [],
         searchDomains: [String] = [],
         pacId: String = "",
         pacEnabled: Bool = false) {
        self.id = id
        self.name = name
        self.mode = mode
        self.ip = ip
        self.mask = mask
        self.gateway = gateway
        self.dns = dns
        self.searchDomains = searchDomains
        self.pacId = pacId
        self.pacEnabled = pacEnabled
    }

    enum CodingKeys: String, CodingKey {
        case id, name, mode, ip, mask, gateway, dns, searchDomains, pacId, pacEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? "dhcp"
        ip = try c.decodeIfPresent(String.self, forKey: .ip) ?? ""
        mask = try c.decodeIfPresent(String.self, forKey: .mask) ?? "255.255.255.0"
        gateway = try c.decodeIfPresent(String.self, forKey: .gateway) ?? ""
        dns = try c.decodeIfPresent([String].self, forKey: .dns) ?? []
        searchDomains = try c.decodeIfPresent([String].self, forKey: .searchDomains) ?? []
        pacId = try c.decodeIfPresent(String.self, forKey: .pacId) ?? ""
        pacEnabled = try c.decodeIfPresent(Bool.self, forKey: .pacEnabled) ?? false
    }

    var modeTitle: String { mode == "dhcp" ? "自动获取" : "手动设置" }

    var ipSummary: String {
        if mode == "dhcp" { return "DHCP" }
        if ip.isEmpty { return "未设置" }
        return "\(ip) / \(mask)"
    }

    var pacSummary: String {
        guard pacEnabled else { return "不改动" }
        if let p = ConfigStore.shared.pacProfile(id: pacId) {
            return p.url.isEmpty ? "（未填地址）" : p.url
        }
        return "（未选择）"
    }

    var detailLine: String {
        var s: String
        if mode == "dhcp" {
            s = "自动获取 IP（DHCP）"
        } else {
            s = "IP \(ip)  掩码 \(mask)"
            if !gateway.isEmpty { s += "  网关 \(gateway)" }
        }
        if !dns.isEmpty { s += "  DNS \(dns.joined(separator: ", "))" }
        if !searchDomains.isEmpty { s += "  域 \(searchDomains.joined(separator: ", "))" }
        if pacEnabled {
            if let p = ConfigStore.shared.pacProfile(id: pacId) {
                s += "  PAC \(p.name)"
            } else {
                s += "  PAC 已启用（未选择配置）"
            }
        }
        return s
    }
}

/// 旧版本结构（PAC 内嵌在场景里），仅用于迁移
struct LegacyNetConfig: Codable {
    var id: String
    var name: String
    var mode: String
    var ip: String
    var mask: String
    var gateway: String
    var dns: [String]
    var searchDomains: [String]
    var pacURL: String
    var pacEnabled: Bool
}

struct AppData: Codable {
    var configs: [NetConfig]
    var pacs: [PACProfile]
    var settings: AppSettings

    init(configs: [NetConfig], pacs: [PACProfile], settings: AppSettings = AppSettings()) {
        self.configs = configs
        self.pacs = pacs
        self.settings = settings
    }

    enum CodingKeys: String, CodingKey { case configs, pacs, settings }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configs = try c.decodeIfPresent([NetConfig].self, forKey: .configs) ?? []
        pacs = try c.decodeIfPresent([PACProfile].self, forKey: .pacs) ?? []
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
    }
}

// ==================== 存储 ====================

final class ConfigStore {
    static let shared = ConfigStore()

    var data = AppData(configs: [], pacs: [], settings: AppSettings())
    private let fileURL: URL
    private(set) var didMigrate = false

    private init() {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("IP切换器", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("configs.json")
        load()
    }

    var configs: [NetConfig] {
        get { data.configs }
        set { data.configs = newValue; save() }
    }

    var pacs: [PACProfile] {
        get { data.pacs }
        set { data.pacs = newValue; save() }
    }

    var settings: AppSettings {
        get { data.settings }
        set { data.settings = newValue; save() }
    }

    var storePath: String { fileURL.path }

    func pacProfile(id: String) -> PACProfile? {
        guard !id.isEmpty else { return nil }
        return data.pacs.first { $0.id == id }
    }

    // MARK: 读写

    private func load() {
        guard let raw = try? Data(contentsOf: fileURL) else {
            seedDefaults()
            return
        }
        let dec = JSONDecoder()
        if let app = try? dec.decode(AppData.self, from: raw) {
            data = app
            normalize()
            return
        }
        if let legacy = try? dec.decode([LegacyNetConfig].self, from: raw) {
            data = migrate(legacy)
            didMigrate = true
            save()
            return
        }
        seedDefaults()
    }

    private func normalize() {
        // 场景允许为空（用户主动删光），这里不自动补默认，避免删了又冒出来
        if !data.settings.pacId.isEmpty && pacProfile(id: data.settings.pacId) == nil {
            data.settings.pacId = ""
            data.settings.pacEnabled = false
        }
        for i in data.configs.indices where !data.configs[i].pacId.isEmpty {
            if pacProfile(id: data.configs[i].pacId) == nil {
                data.configs[i].pacId = ""
                data.configs[i].pacEnabled = false
            }
        }
    }

    private func seedDefaults() {
        data = AppData(configs: ConfigStore.defaultConfigs(),
                       pacs: ConfigStore.defaultPACs(),
                       settings: AppSettings())
        save()
    }

    /// 旧格式迁移：把场景里用到的 PAC 地址抽取成独立 PAC 配置
    private func migrate(_ legacy: [LegacyNetConfig]) -> AppData {
        var pacs: [PACProfile] = []
        var configs: [NetConfig] = []

        for old in legacy {
            var cfg = NetConfig(id: old.id, name: old.name, mode: old.mode, ip: old.ip,
                                mask: old.mask, gateway: old.gateway, dns: old.dns,
                                searchDomains: old.searchDomains)
            cfg.pacEnabled = old.pacEnabled
            let url = old.pacURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !url.isEmpty {
                if let exist = pacs.first(where: { $0.url == url }) {
                    cfg.pacId = exist.id
                } else {
                    let p = PACProfile(name: "PAC \(pacs.count + 1)", url: url)
                    pacs.append(p)
                    cfg.pacId = p.id
                }
            }
            if cfg.pacId.isEmpty { cfg.pacEnabled = false }
            configs.append(cfg)
        }

        if pacs.isEmpty { pacs = ConfigStore.defaultPACs() }
        if configs.isEmpty { configs = ConfigStore.defaultConfigs() }
        return AppData(configs: configs, pacs: pacs, settings: AppSettings())
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(self.data) {
            try? data.write(to: fileURL, options: .atomic)
        }
        NotificationCenter.default.post(name: .init("configsChanged"), object: nil)
    }

    static func defaultPACs() -> [PACProfile] {
        [
            PACProfile(name: "PAC 1", url: ""),
            PACProfile(name: "PAC 2", url: "")
        ]
    }

    static func defaultConfigs() -> [NetConfig] {
        [
            NetConfig(name: "自动获取 (DHCP)", mode: "dhcp")
        ]
    }
}

// ==================== 免密授权（sudoers 规则） ====================

enum SudoGrant {
    static let rulePath = "/etc/sudoers.d/ipswitcher"

    static func ruleText() -> String {
        "\(NSUserName()) ALL=(root) NOPASSWD: /usr/sbin/networksetup"
    }

    static func isInstalled() -> Bool {
        FileManager.default.fileExists(atPath: rulePath)
    }

    private static var cachedOK = false
    private static var cachedAt = Date.distantPast

    /// 实测：不输密码能否执行 networksetup（结果缓存 5 秒）
    static func isWorking() -> Bool {
        let now = Date()
        if now.timeIntervalSince(cachedAt) < 5 { return cachedOK }
        let r = NetTool.run("/usr/bin/sudo", ["-n", "/usr/sbin/networksetup", "-listnetworkserviceorder"], timeout: 10)
        cachedOK = (r.code == 0)
        cachedAt = now
        return cachedOK
    }

    /// 当前程序是否可用免密：规则在 + 版本匹配 + 实测可用
    static func effective() -> Bool {
        let st = ConfigStore.shared.settings
        return st.sudoEnabled && st.sudoVersion == AppVersion && isWorking()
    }

    static func install() -> (ok: Bool, message: String) {
        let rule = ruleText()
        let script = """
        #!/bin/sh
        set -e
        TMP="/tmp/ipswitcher_sudoers_$$"
        cat > "$TMP" <<'IPS_RULE_EOF'
        \(rule)
        IPS_RULE_EOF
        chmod 0440 "$TMP"
        /usr/sbin/visudo -c -f "$TMP" >/dev/null
        install -m 0440 -o root -g wheel "$TMP" "/etc/sudoers.d/ipswitcher"
        if /usr/sbin/visudo -c >/dev/null; then
            rm -f "$TMP"
            echo IPS_OK
        else
            rm -f "/etc/sudoers.d/ipswitcher"
            rm -f "$TMP"
            exit 1
        fi
        """
        let r = NetTool.runAsAdmin(script)
        let out = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return (r.ok && out.contains("IPS_OK"), out)
    }

    static func uninstall() -> (ok: Bool, message: String) {
        let script = """
        #!/bin/sh
        rm -f "/etc/sudoers.d/ipswitcher"
        /usr/sbin/visudo -c >/dev/null || exit 1
        echo IPS_OK
        """
        let r = NetTool.runAsAdmin(script)
        let out = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return (r.ok, out)
    }
}

// ==================== 网络命令 ====================

struct NetService {
    let name: String
    let device: String
}

enum NetTool {

    @discardableResult
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 20) -> (code: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
        } catch {
            return (-1, "无法执行 \(path)：\(error.localizedDescription)")
        }
        // 超时看门狗：到点仍未结束就终止，避免 readDataToEndOfFile 一直阻塞（如 arp / whois 卡住）
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + max(1, timeout), execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    static func services() -> [NetService] {
        let out = run("/usr/sbin/networksetup", ["-listnetworkserviceorder"]).output
        var result: [NetService] = []
        var pending: String? = nil
        for raw in out.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("("), line.contains(") ") {
                guard let r = line.range(of: ") ") else { continue }
                var name = String(line[r.upperBound...])
                if name.hasPrefix("*") {
                    name = String(name.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                pending = name
            } else if line.contains("Device:") {
                var device = ""
                if let dr = line.range(of: "Device:") {
                    device = String(line[dr.upperBound...])
                        .replacingOccurrences(of: ")", with: "")
                        .trimmingCharacters(in: .whitespaces)
                }
                if let n = pending {
                    result.append(NetService(name: n, device: device))
                    pending = nil
                }
            }
        }
        return result
    }

    static func defaultDevice() -> String? {
        let out = run("/sbin/route", ["-n", "get", "default"]).output
        for line in out.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("interface:") {
                return t.replacingOccurrences(of: "interface:", with: "")
                    .trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    static func pacState(service: String) -> (url: String, enabled: Bool) {
        let out = run("/usr/sbin/networksetup", ["-getautoproxyurl", service]).output
        var url = ""
        var enabled = false
        for line in out.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("URL:") {
                url = String(t.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            } else if t.hasPrefix("Enabled:") {
                enabled = String(t.dropFirst(8)).trimmingCharacters(in: .whitespaces).lowercased() == "yes"
            }
        }
        return (url, enabled)
    }

    struct SvcInfo {
        var mode: String   // DHCP / 手动 / 自动 …
        var ip: String     // 无 IP 时为 "—"
        var up: Bool       // 链路是否处于 active
    }

    static func info(service: String, device: String) -> SvcInfo {
        let out = run("/usr/sbin/networksetup", ["-getinfo", service]).output
        var mode = "—"
        var ip = "—"
        for (i, raw) in out.split(separator: "\n").enumerated() {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if i == 0 {
                if line.contains("DHCP") { mode = "DHCP" }
                else if line.contains("Manual") { mode = "手动" }
                else if line.contains("BootP") { mode = "BootP" }
                else if !line.isEmpty { mode = line }
            }
            if line.hasPrefix("IP address:") {
                let v = line.replacingOccurrences(of: "IP address:", with: "")
                    .trimmingCharacters(in: .whitespaces)
                if !v.isEmpty && v.lowercased() != "none" { ip = v }
            }
        }
        var link = false
        if !device.isEmpty {
            let ifc = run("/sbin/ifconfig", [device]).output
            if !ifc.isEmpty { link = ifc.contains("status: active") }
        }
        let up = device.isEmpty ? (ip != "—") : link
        return SvcInfo(mode: mode, ip: ip, up: up)
    }

    // ---- 工具：TCP 探测（三次握手） ----
    static func tcpProbe(host: String, port: Int32, timeoutMs: Int32) -> (ok: Bool, ms: Double, msg: String) {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>? = nil
        let rc = getaddrinfo(host, String(port), &hints, &res)
        if rc != 0 || res == nil {
            return (false, 0, "解析主机失败：\(String(cString: gai_strerror(rc)))")
        }
        defer { freeaddrinfo(res) }
        var cur = res
        var lastMsg = "无法建立套接字"
        while let ai = cur {
            let fd = socket(ai.pointee.ai_family, ai.pointee.ai_socktype, ai.pointee.ai_protocol)
            if fd >= 0 {
                let flags = fcntl(fd, F_GETFL, 0)
                fcntl(fd, F_SETFL, flags | O_NONBLOCK)
                let t0 = Date()
                let cr = connect(fd, ai.pointee.ai_addr, ai.pointee.ai_addrlen)
                if cr == 0 {
                    let ms = Date().timeIntervalSince(t0) * 1000
                    close(fd)
                    return (true, ms, "已连接")
                }
                if errno == EINPROGRESS {
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let pr = poll(&pfd, 1, timeoutMs)
                    if pr > 0 {
                        var soerr: Int32 = 0
                        var slen = Int32(MemoryLayout<Int32>.size)
                        getsockopt(fd, SOL_SOCKET, SO_ERROR, &soerr, &slen)
                        let ms = Date().timeIntervalSince(t0) * 1000
                        close(fd)
                        if soerr == 0 { return (true, ms, "已连接") }
                        return (false, 0, String(cString: strerror(soerr)))
                    }
                    close(fd)
                    return (false, 0, "超时（\(timeoutMs) ms 内未完成握手）")
                }
                lastMsg = String(cString: strerror(errno))
                close(fd)
            }
            cur = ai.pointee.ai_next
        }
        return (false, 0, lastMsg)
    }

    // ---- 工具：UDP 探测 ----
    static func udpProbe(host: String, port: Int32, timeoutMs: Int32, payload: String) -> String {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        var res: UnsafeMutablePointer<addrinfo>? = nil
        let rc = getaddrinfo(host, String(port), &hints, &res)
        if rc != 0 || res == nil {
            return ("解析主机失败：\(String(cString: gai_strerror(rc)))")
        }
        defer { freeaddrinfo(res) }

        var data = Data()
        if payload.isEmpty {
            // 合法的 DNS 查询：example.com A 记录（很多 UDP 服务会对无意义载荷静默丢弃）
            var q = Data([0xAA, 0xBB, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
            q.append(0x07)
            q.append(contentsOf: Array("example".utf8))
            q.append(0x03)
            q.append(contentsOf: Array("com".utf8))
            q.append(0x00)
            q.append(contentsOf: [0x00, 0x01, 0x00, 0x01])
            data = q
        } else {
            data = (payload.data(using: .utf8) ?? Data())
        }

        let fd = socket(res!.pointee.ai_family, SOCK_DGRAM, 0)
        if fd < 0 {
            return "无法建立 UDP 套接字：\(String(cString: strerror(errno)))"
        }
        defer { close(fd) }
        let flags = fcntl(fd, F_GETFL, 0)
        fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        _ = connect(fd, res!.pointee.ai_addr, res!.pointee.ai_addrlen)

        var log: [String] = []
        log.append("目标：\(host):\(port)   载荷 \(data.count) 字节")
        let t0 = Date()
        var sent = false
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            if let base = buf.baseAddress {
                let n = send(fd, base, data.count, 0)
                sent = (n >= 0)
            }
        }
        if !sent {
            log.append("发送失败：\(String(cString: strerror(errno)))")
            return log.joined(separator: "\n")
        }

        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let pr = poll(&pfd, 1, timeoutMs)
        let ms = Date().timeIntervalSince(t0) * 1000
        if pr > 0 {
            var buf = [UInt8](repeating: 0, count: 4096)
            let n = recv(fd, &buf, 4096, 0)
            if n > 0 {
                log.append(String(format: "✅ 收到回包 %.1f ms，%d 字节 —— 对端服务有应答", ms, n))
            } else {
                let e = errno
                if e == ECONNREFUSED {
                    log.append("❌ 收到 ICMP 端口不可达 —— 该端口当前没有服务监听")
                } else {
                    log.append("⚠️ 读取出错：\(String(cString: strerror(e)))")
                }
            }
        } else {
            log.append(String(format: "⚠️ %d ms 内没有回包", timeoutMs))
            log.append("   UDP 无连接：没有回包不代表端口关闭，服务可能只收不回，或被中间设备静默丢弃。")
        }
        return log.joined(separator: "\n")
    }

    // ---- 工具：IP 归属地（ip-api 批量查询 + 本地缓存）----
    static let geoLock = NSLock()
    nonisolated(unsafe) static var geoCache: [String: (geo: String, isp: String, coord: String)] = [:]

    /// 环回、私有网段、链路本地、CGNAT 一律视为内网，不去查归属地
    static func isLocalIP(_ ip: String) -> Bool {
        let p = ip.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4 else { return true }
        switch p[0] {
        case 0, 10, 127: return true
        case 169 where p[1] == 254: return true
        case 172 where (16...31).contains(p[1]): return true
        case 192 where p[1] == 168: return true
        case 100 where (64...127).contains(p[1]): return true
        default: return false
        }
    }

    /// 从 "1.2.3.4:443" 里取出 IPv4，IPv6 / 通配 / 无对端返回 nil
    static func extractIPv4(_ addr: String) -> String? {
        let s = addr.trimmingCharacters(in: .whitespaces)
        if s.isEmpty || s == "—" || s == "*" { return nil }
        var host = String(s.split(separator: ":").first ?? "")
        if host.hasPrefix("[") { return nil }
        if host.contains(".") {
            host = host.trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            let nums = host.split(separator: ".").compactMap { Int($0) }
            if nums.count == 4, nums.allSatisfy({ $0 >= 0 && $0 <= 255 }) { return host }
        }
        return nil
    }

    /// 批量补齐归属地，返回 ip -> (地理文案, ISP 文案)（含缓存命中与内网标注）
    static func geoFill(ips: [String]) -> [String: (geo: String, isp: String, coord: String)] {
        var uniq: [String] = []
        geoLock.lock()
        for ip in ips where !ip.isEmpty && !isLocalIP(ip) {
            if geoCache[ip] == nil && !uniq.contains(ip) { uniq.append(ip) }
        }
        geoLock.unlock()

        if !uniq.isEmpty {
            var results: [String: (geo: String, isp: String, coord: String)] = [:]
            var idx = 0
            while idx < uniq.count {
                let chunk = Array(uniq[idx..<min(idx + 100, uniq.count)])
                idx += 100
                var req = URLRequest(url: URL(string: "http://ip-api.com/batch?lang=zh-CN&fields=query,status,country,regionName,city,district,lat,lon,isp,as")!)
                req.httpMethod = "POST"
                req.timeoutInterval = 4
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let body = chunk.map { "{\"query\":\"\($0)\"}" }.joined(separator: ",")
                req.httpBody = "[\(body)]".data(using: .utf8)
                let sem = DispatchSemaphore(value: 0)
                let box = NSMutableData()
                URLSession.shared.dataTask(with: req) { d, _, _ in
                    if let d = d { box.append(d) }
                    sem.signal()
                }.resume()
                _ = sem.wait(timeout: .now() + 5)
                if box.length > 0,
                   let arr = try? JSONSerialization.jsonObject(with: box as Data) as? [[String: Any]] {
                    for item in arr {
                        guard let q = item["query"] as? String else { continue }
                        if (item["status"] as? String) != "success" {
                            results[q] = ("—", "", "")
                            continue
                        }
                        var segs: [String] = []
                        for k in ["country", "regionName", "city", "district"] {
                            if let v = item[k] as? String, !v.isEmpty, v != "0" { segs.append(v) }
                        }
                        var t = segs.joined(separator: " ")
                        if t.isEmpty { t = "—" }
                        var tail = ""
                        if let isp = item["isp"] as? String, !isp.isEmpty {
                            var aStr = ""
                            if let a = item["as"] as? String, !a.isEmpty,
                               let code = a.split(separator: " ").first {
                                aStr = " \(code)"
                            }
                            tail = isp + aStr
                        }
                        var coord = ""
                        if let la = item["lat"] as? Double, let lo = item["lon"] as? Double,
                           la != 0 || lo != 0 {
                            coord = String(format: "(%.4f, %.4f)", la, lo)
                        }
                        results[q] = (t, tail, coord)
                    }
                }
            }
            geoLock.lock()
            for (k, v) in results { geoCache[k] = v }
            geoLock.unlock()
        }

        var out: [String: (geo: String, isp: String, coord: String)] = [:]
        geoLock.lock()
        for ip in ips where !ip.isEmpty {
            if isLocalIP(ip) { out[ip] = ("内网 / 本机", "", "") }
            else if let v = geoCache[ip] { out[ip] = v }
        }
        geoLock.unlock()
        return out
    }

    // ---- 工具：解析主机 / 连通测试 / 端口扫描 / WHOIS / Traceroute ----

    /// 解析出目标 IPv4（目标本身是 IPv4 直接返回）
    static func resolveIPv4(_ host: String) -> String? {
        if extractIPv4(host) != nil { return host }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>? = nil
        guard getaddrinfo(host, nil, &hints, &res) == 0, let head = res else { return nil }
        defer { freeaddrinfo(res) }
        var cur: UnsafeMutablePointer<addrinfo>? = head
        while let ai = cur {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(ai.pointee.ai_addr, ai.pointee.ai_addrlen, &buf,
                           socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: buf)
            }
            cur = ai.pointee.ai_next
        }
        return nil
    }

    /// 归属地文案：“中国 四川 成都  (30.5723, 104.067)  China Unicom AS4837”
    /// 归属地 + 运营商简称 + AS 号：如「广东深圳电信 AS17816」（不带国家、不带经纬度）
    static func shortGeo(_ geo: String, isp: String) -> String {
        let parts = geo.split(separator: " ").map(String.init).filter { !$0.isEmpty && $0 != "—" }
        let hasCJK = geo.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        var segs: [String] = []
        for raw in parts {
            if raw == "中国" || raw == "China" { continue }
            // 中文地名里夹带的英文区县（如 Xicheng District）直接丢掉
            if hasCJK && raw.unicodeScalars.contains(where: { $0.value < 128 }) { continue }
            // 直辖市「上海市 上海市」这类重复只留一个
            if segs.contains(where: { $0.contains(raw) || raw.contains($0) }) { continue }
            segs.append(raw)
        }
        let place = hasCJK ? segs.joined() : segs.joined(separator: " ")
        let carrier = carrierShort(isp)
        let asCode = firstASCode(isp)
        let tail = carrier + (asCode.isEmpty ? "" : (carrier.isEmpty ? asCode : " " + asCode))
        if place.isEmpty { return tail.isEmpty ? "—" : tail }
        return tail.isEmpty ? place : place + tail
    }

    /// 运营商全称 → 中文简称
    static func carrierShort(_ isp: String) -> String {
        let u = isp.uppercased()
        guard !u.isEmpty else { return "" }
        if u.contains("UNICOM") || u.contains("CUCC") || u.contains("LIANTONG") { return "联通" }
        if u.contains("CHINANET") || u.contains("CHINA169") || u.contains("CNC")
            || u.contains("TELECOM") || u.contains("CTCC") { return "电信" }
        if u.contains("CMCC") || u.contains("CHINA MOBILE") || u.contains("MOBILE") { return "移动" }
        if u.contains("CERNET") || u.contains("EDU.CN") || u.contains("UNIVERSITY") { return "教育网" }
        if u.contains("ALIYUN") || u.contains("ALIBABA") { return "阿里云" }
        if u.contains("TENCENT") { return "腾讯云" }
        if u.contains("HUAWEI") { return "华为云" }
        if u.contains("GOOGLE") { return "谷歌" }
        if u.contains("AMAZON") { return "AWS" }
        if u.contains("CLOUDFLARE") { return "Cloudflare" }
        if u.contains("MICROSOFT") || u.contains("AZURE") { return "Azure" }
        if u.contains("BGP") || u.contains("BACKBONE") || u.contains("NETWORK") { return "" }
        // 未知：取全称前两段，避免整串英文太长
        let words = isp.split(separator: " ").prefix(2)
        return words.joined(separator: " ")
    }

    /// 从 ISP 文本里抠出 AS 号（如 AS17816）
    static func firstASCode(_ isp: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "AS\\d{1,10}", options: [.caseInsensitive]) else { return "" }
        let ns = isp as NSString
        if let m = re.firstMatch(in: isp, range: NSRange(location: 0, length: ns.length)) {
            return ns.substring(with: m.range).uppercased()
        }
        return ""
    }

    static func geoText(_ g: (geo: String, isp: String, coord: String)) -> String {
        var s = g.geo
        if !g.coord.isEmpty { s += "  " + g.coord }
        if !g.isp.isEmpty { s += "  " + g.isp }
        return s
    }

    /// 把 ping 的原始输出整理成逐包 + 统计 + 归属地
    static func formatPing(host: String, output: String) -> String {
        var lines: [String] = []
        var ip = ""
        var rtts: [Double] = []
        var seq = 0
        let replyRe = try? NSRegularExpression(pattern: "icmp_seq=(\\d+).*ttl=(\\d+).*time=([0-9.]+)")
        let fromRe = try? NSRegularExpression(pattern: "from ([0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+)")
        let tmoRe = try? NSRegularExpression(pattern: "Request timeout for icmp_seq (\\d+)")
        for raw in output.split(separator: "\n") {
            let line = String(raw)
            if ip.isEmpty, let re = fromRe,
               let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let rr = Range(m.range(at: 1), in: line) { ip = String(line[rr]) }
            if let re = replyRe,
               let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let r1 = Range(m.range(at: 1), in: line),
               let r2 = Range(m.range(at: 2), in: line),
               let r3 = Range(m.range(at: 3), in: line) {
                seq += 1
                let ms = Double(line[r3]) ?? 0
                rtts.append(ms)
                lines.append(String(format: "第 %d 包  ✅ %6.1f ms   TTL %@", seq, ms, String(line[r2])))
            } else if let re = tmoRe,
                      let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      let r1 = Range(m.range(at: 1), in: line) {
                seq += 1
                lines.append("第 \(seq) 包  ❌ 超时（icmp_seq=\(line[r1])）")
            }
        }
        if lines.isEmpty {
            lines.append("（没有收到任何 ICMP 回包）")
        }
        var out: [String] = []
        out.append("目标：\(host)" + (ip.isEmpty ? "" : " (\(ip))"))
        out.append("")
        out += lines
        if let stat = output.split(separator: "\n").last(where: { $0.contains("packets transmitted") }) {
            out.append("")
            out.append("统计：" + stat.trimmingCharacters(in: .whitespaces))
        }
        if !rtts.isEmpty {
            let mn = rtts.min()!, mx = rtts.max()!, avg = rtts.reduce(0, +) / Double(rtts.count)
            out.append("成功 \(rtts.count) 包   最小 " + String(format: "%.1f", mn) + " / 平均 " + String(format: "%.1f", avg) + " / 最大 " + String(format: "%.1f", mx) + " ms")
        }
        let tipIP = ip.isEmpty ? (resolveIPv4(host) ?? "") : ip
        if !tipIP.isEmpty, let g = geoFill(ips: [tipIP])[tipIP] {
            out.append("归属地：" + geoText(g))
        }
        return out.joined(separator: "\n")
    }

    /// 端口表达式：22,80,443,8080,1-1024
    static func parsePortSpec(_ s: String) -> [Int32] {
        var set = Set<Int32>()
        for part in s.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " || $0 == ";" || $0 == "；" }) {
            let t = String(part).trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            if let dash = t.firstIndex(of: "-") {
                let lo = Int32(t[..<dash].trimmingCharacters(in: .whitespaces)) ?? 0
                let hi = Int32(t[t.index(after: dash)...].trimmingCharacters(in: .whitespaces)) ?? 0
                if lo > 0, hi >= lo {
                    for p in lo...min(hi, 65535) { set.insert(p) }
                }
            } else if let p = Int32(t), p > 0, p < 65536 {
                set.insert(p)
            }
        }
        return set.sorted()
    }

    /// TCP connect 并发扫描
    static func scanPorts(host: String, ports: [Int32], timeoutMs: Int32) -> String {
        var openList: [(port: Int32, ms: Double)] = []
        var closed = 0
        var filtered = 0
        let lock = NSLock()
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 64
        let group = DispatchGroup()
        for p in ports {
            group.enter()
            queue.addOperation {
                let r = NetTool.tcpProbe(host: host, port: p, timeoutMs: timeoutMs)
                lock.lock()
                if r.ok {
                    openList.append((p, r.ms))
                } else if r.msg.lowercased().contains("refused") {
                    closed += 1
                } else {
                    filtered += 1
                }
                lock.unlock()
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + Double(ports.count) * 0.6 + 30)
        openList.sort { $0.port < $1.port }

        var out: [String] = []
        out.append("端口扫描：\(host)    共 \(ports.count) 个端口，单端口超时 \(timeoutMs) ms（TCP connect）")
        out.append("")
        if openList.isEmpty {
            out.append("开放端口：没有发现")
            out.append("关闭（对端拒绝）\(closed) 个   过滤/无响应 \(filtered) 个")
            if filtered > 0 && closed == 0 {
                out.append("")
                out.append("说明：全部过滤通常是防火墙直接丢包，属正常防护，不代表设备不在。")
            }
        } else {
            out.append("开放端口 \(openList.count) 个：")
            for it in openList {
                out.append("  " + String(it.port) + String(repeating: " ", count: max(1, 7 - String(it.port).count)) + "✅ " + String(format: "%6.1f", it.ms) + " ms")
            }
            out.append("")
            out.append("关闭（对端拒绝）\(closed) 个   过滤/无响应 \(filtered) 个")
        }
        if let ip = resolveIPv4(host), let g = geoFill(ips: [ip])[ip] {
            out.append("")
            out.append("目标归属地：" + geoText(g))
        }
        return out.joined(separator: "\n")
    }

    /// 建立到指定 IP:端口 的 TCP 连接，返回 fd（非阻塞 connect + poll）
    static func sockConnect(_ ip: String, _ port: UInt16, timeoutMs: Int32) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        if fd < 0 { return nil }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        if inet_pton(AF_INET, ip, &addr.sin_addr) != 1 { close(fd); return nil }
        let flags = fcntl(fd, F_GETFL, 0)
        fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let cr = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if cr == 0 { return fd }
        if errno != EINPROGRESS { close(fd); return nil }
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let pr = poll(&pfd, 1, timeoutMs)
        if pr <= 0 { close(fd); return nil }
        var soerr: Int32 = 0
        var slen = Int32(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &soerr, &slen)
        if soerr != 0 { close(fd); return nil }
        return fd
    }

    /// 发一次 WHOIS 查询（TCP 43）
    static func whoisQuery(_ server: String, _ query: String, timeoutMs: Int32 = 8000) -> String {
        guard let ip = resolveIPv4(server) else { return "（无法解析 whois 服务器 \(server)）" }
        guard let fd = sockConnect(ip, 43, timeoutMs: timeoutMs) else {
            return "（连不上 \(server):43，可能被网络拦截）"
        }
        defer { close(fd) }
        let req = query + "\r\n"
        _ = req.withCString { send(fd, $0, strlen($0), 0) }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 8192)
        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
        while Date() < deadline {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pr = poll(&pfd, 1, 500)
            if pr < 0 { break }
            if pr == 0 { continue }
            let n = recv(fd, &buf, buf.count, 0)
            if n <= 0 { break }
            out.append(buf, count: n)
        }
        if let s = String(data: out, encoding: .utf8) { return s }
        if let s = String(data: out, encoding: .isoLatin1) { return s }
        return "（返回数据无法解码，\(out.count) 字节）"
    }

    /// 从 WHOIS 文本里挖出上游服务器
    static func whoisReferralHost(_ text: String, selfHost: String) -> String? {
        for raw in text.split(separator: "\n") {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            let low = line.lowercased()
            var value: String? = nil
            for key in ["referralserver:", "refer:", "whois:"] where low.hasPrefix(key) {
                value = String(line.dropFirst(key.count)).trimmingCharacters(in: .whitespaces)
            }
            guard var v = value, !v.isEmpty else { continue }
            if v.lowercased().hasPrefix("whois://") { v = String(v.dropFirst(8)) }
            if let slash = v.firstIndex(of: "/") { v = String(v[..<slash]) }
            v = v.trimmingCharacters(in: CharacterSet(charactersIn: " .;,")).lowercased()
            if v.contains("."), v != selfHost { return v }
        }
        return nil
    }

    /// WHOIS：IANA 找注册局，再沿 ReferralServer 追一层
    static func whoisLookup(_ target: String) -> String {
        var server = "whois.iana.org"
        var seen = Set<String>()
        var parts: [String] = []
        parts.append("查询目标：\(target)")
        parts.append("")
        for _ in 0..<3 {
            if seen.contains(server) { break }
            seen.insert(server)
            let text = whoisQuery(server, target)
            parts.append("===== \(server) =====")
            parts.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
            parts.append("")
            if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 20 {
                // 有些注册局（如 arin）对部分来源直接空响应，换备用服务器再试
                for alt in ["whois.apnic.net", "whois.ripe.net"] where !seen.contains(alt) {
                    let t2 = whoisQuery(alt, target)
                    if t2.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20 {
                        parts.append("===== \(alt)（\(server) 无响应，改用备用）=====")
                        parts.append(t2.trimmingCharacters(in: .whitespacesAndNewlines))
                        parts.append("")
                        seen.insert(alt)
                        break
                    }
                }
                break
            }
            if let next = whoisReferralHost(text, selfHost: server), !seen.contains(next) {
                server = next
            } else {
                break
            }
        }
        return parts.joined(separator: "\n")
    }

    /// 判断一个 token 是不是 IPv4（不含端口、小数时延）
    static func isIPv4Token(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        for p in parts {
            guard p.count <= 3, let v = Int(p), v >= 0, v <= 255 else { return false }
        }
        return true
    }

    /// Traceroute 探测方式
    enum TraceMode {
        case udp, icmpEcho, tcp443
        var label: String {
            switch self {
            case .udp: return "UDP"
            case .icmpEcho: return "ICMP"
            case .tcp443: return "TCP443"
            }
        }
        var extraArgs: [String] {
            switch self {
            case .udp: return []
            case .icmpEcho: return ["-I"]
            case .tcp443: return ["-P", "tcp", "-p", "443"]
            }
        }
    }

    /// Traceroute：逐跳实时输出（回调结构化跳信息，归属地由调用方异步补）
    static func traceRoute(host: String, maxHops: Int, waitSec: Int, mode: TraceMode,
                           firstTTL: Int = 1,
                           onSpawn: ((Process) -> Void)? = nil,
                           onHop: @escaping (TraceHopInfo) -> Void,
                           onEnd: @escaping () -> Void) {
        let targetIP = resolveIPv4(host) ?? ""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/traceroute")
        p.arguments = ["-n", "-f", "\(max(1, firstTTL))", "-m", "\(maxHops)",
                       "-w", "\(waitSec)", "-q", "3"] + mode.extraArgs + [host]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
        } catch {
            onEnd()
            return
        }
        onSpawn?(p)

        var lastHop = 0
        func handleLine(_ line: String) {
            let t = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard !t.isEmpty else { return }
            var n = lastHop
            var start = 0
            if let x = Int(t[0]) {
                n = x
                lastHop = x
                start = 1
            }
            guard n > 0 else { return }
            // 一行的格式可能是「4  * 119.6.197.205 (…) 39.798 ms *」，
            // 也可能是不带跳号的续行「    101.207.233.73 (…) 5.835 ms」，
            // 所以按 token 扫描，收齐所有 IPv4 与时延，不再只看第二个字段。
            var ips: [String] = []
            var vals: [Double] = []
            var i = start
            while i < t.count {
                var tok = t[i]
                if tok.hasPrefix("(") && tok.hasSuffix(")") {
                    tok = String(tok.dropFirst().dropLast())
                }
                if isIPv4Token(tok) {
                    ips.append(tok)
                } else if tok == "ms", i > 0, let d = Double(t[i - 1]) {
                    vals.append(d)
                }
                i += 1
            }
            let ip = ips.first ?? ""
            let isTarget = !targetIP.isEmpty && ips.contains(targetIP)
            onHop(TraceHopInfo(n: n, ip: ip,
                               avgMs: vals.isEmpty ? nil : vals.reduce(0, +) / Double(vals.count),
                               isTarget: isTarget, mode: mode.label))
        }

        var buffer = Data()
        let fh = pipe.fileHandleForReading
        while true {
            let d = fh.availableData
            if d.isEmpty { break }
            buffer.append(d)
            while let nl = buffer.firstIndex(of: 10) {
                let lineData = buffer[buffer.startIndex..<nl]
                buffer.removeSubrange(buffer.startIndex...nl)
                handleLine(String(data: lineData, encoding: .utf8) ?? "")
            }
        }
        if !buffer.isEmpty {
            handleLine(String(data: buffer, encoding: .utf8) ?? "")
        }
        p.waitUntilExit()
        onEnd()
    }

    // ---- 工具：TCP / UDP 会话列表 ----
    static func connections(proto: String) -> [ToolsWindow.ConnRow] {
        // macOS 26 起 netstat 在 GUI 进程里读不到 PCB 表（-an 只有 multipath/UNIX 段），
        // 因此主数据源改用 lsof；lsof 无结果时再退回 netstat 解析。
        let isUDP = proto.lowercased().hasPrefix("udp")
        let keyword = isUDP ? "UDP" : "TCP"
        let rr = run("/usr/sbin/lsof", ["-nP", isUDP ? "-iUDP" : "-iTCP"], timeout: 20)
        var rows: [ToolsWindow.ConnRow] = []
        for raw in rr.output.split(separator: "\n") {
            let t = raw.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            // 列：COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME (STATE)
            guard let idx = t.firstIndex(of: keyword), idx >= 6, idx + 1 < t.count else { continue }
            let name = t[idx + 1]
            var state = ""
            if idx + 2 < t.count {
                state = t[(idx + 2)...].joined(separator: " ")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "() "))
            }
            let parts = name.components(separatedBy: "->")
            let local = parts[0]
            let remote = parts.count > 1 ? parts[1] : "—"
            rows.append(ToolsWindow.ConnRow(proto: keyword,
                                            process: "\(t[0]) (\(t[1]))",
                                            local: local,
                                            remote: remote,
                                            state: state.isEmpty ? "—" : state))
        }
        if !rows.isEmpty { return rows }

        // fallback：netstat -an 解析
        let out = run("/usr/sbin/netstat", ["-an"], timeout: 15).output
        let want = isUDP ? "udp" : "tcp"
        for line in out.split(separator: "\n") {
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            if f.count < 5 { continue }
            guard f[0].hasPrefix(want) else { continue }
            rows.append(ToolsWindow.ConnRow(proto: f[0], process: "—", local: f[3], remote: f[4],
                                            state: f.count >= 6 ? f[5] : "—"))
        }
        return rows
    }

    /// 服务名 → BSD 设备名（如 Wi-Fi → en0），读 networksetup -listnetworkserviceorder
    static func deviceFor(service: String) -> String {
        let out = run("/usr/sbin/networksetup", ["-listnetworkserviceorder"], timeout: 10).output
        var lines: [String] = []
        for raw in out.split(separator: "\n") {
            let t = String(raw).trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("(") && !t.contains("Hardware Port") {
                // (4) Wi-Fi
                if let r = t.range(of: ") ") {
                    lines.append(String(t[r.upperBound...]))
                }
            } else if t.hasPrefix("(Hardware Port:") {
                lines.append(t)
            }
        }
        // 成对出现：服务名、Hardware Port 行；配对解析设备
        var i = 0
        while i + 1 < lines.count {
            let svc = lines[i]
            let hw = lines[i + 1]
            if svc == service, let r = hw.range(of: "Device:") {
                return hw[r.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " )"))
            }
            i += 2
        }
        return ""
    }

    /// 从 scutil --dns 文本里取指定设备（if_index 里的设备名）的 nameserver
    static func dnsFromScutil(_ text: String, device: String) -> [String] {
        var blocks: [(dev: String, ns: [String])] = []
        var curDev = ""
        var curNS: [String] = []
        for raw in text.split(separator: "\n") {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("resolver #") {
                blocks.append((curDev, curNS))
                curDev = ""; curNS = []
            } else if line.hasPrefix("if_index"), let r = line.range(of: "(") {
                curDev = String(line[r.upperBound...])
                    .replacingOccurrences(of: ")", with: "")
                    .trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("nameserver["), let r = line.range(of: ":") {
                let v = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !v.isEmpty && !curNS.contains(v) { curNS.append(v) }
            }
        }
        blocks.append((curDev, curNS))
        return blocks.first(where: { $0.dev == device && !$0.ns.isEmpty })?.ns ?? []
    }

    /// 从 scutil --dns 文本里取系统搜索域（search domain[N]）
    static func searchDomainsFromScutil(_ text: String) -> [String] {
        var found: [String] = []
        for raw in text.split(separator: "\n") {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("search domain["), let r = line.range(of: ":") else { continue }
            let v = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !v.isEmpty && !found.contains(v) { found.append(v) }
        }
        return found
    }

    /// 系统里这个设备真正在用的 DNS：系统解析器 → DHCP
    static func effectiveDNS(device: String) -> (list: [String], source: String) {
        guard !device.isEmpty else { return ([], "") }
        let sc = run("/usr/sbin/scutil", ["--dns"], timeout: 10).output
        let fromSc = dnsFromScutil(sc, device: device)
        if !fromSc.isEmpty { return (fromSc, "系统解析器") }

        let opt = run("/usr/sbin/ipconfig", ["getoption", device, "domain_name_server"], timeout: 8)
            .output.trimmingCharacters(in: .whitespacesAndNewlines)
        if !opt.isEmpty {
            let list = opt.components(separatedBy: CharacterSet(charactersIn: " ,")).filter { !$0.isEmpty }
            if !list.isEmpty { return (Array(Set(list)).sorted(), "DHCP") }
        }
        return ([], "")
    }

    /// 系统里这个设备真正在用的搜索域：系统解析器 → DHCP（option 119 / option 15）
    static func effectiveSearchDomains(device: String) -> (list: [String], source: String) {
        let sc = run("/usr/sbin/scutil", ["--dns"], timeout: 10).output
        let fromSc = searchDomainsFromScutil(sc)
        if !fromSc.isEmpty { return (fromSc, "系统") }

        guard !device.isEmpty else { return ([], "") }
        for opt in ["domain_search", "domain"] {
            let v = run("/usr/sbin/ipconfig", ["getoption", device, opt], timeout: 8)
                .output.trimmingCharacters(in: .whitespacesAndNewlines)
            if v.isEmpty { continue }
            let list = v.components(separatedBy: CharacterSet(charactersIn: " ,")).filter { !$0.isEmpty }
            if !list.isEmpty { return (list, "DHCP") }
        }
        return ([], "")
    }

    static func status(service: String, device: String = "") -> String {
        let out = run("/usr/sbin/networksetup", ["-getinfo", service]).output
        var map: [String: String] = [:]
        var modeLine = ""
        for raw in out.split(separator: "\n") {
            let line = String(raw)
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            if !trimmedLine.isEmpty && modeLine.isEmpty { modeLine = trimmedLine }
            guard let r = line.range(of: ":") else { continue }
            let k = line[line.startIndex..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            let v = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
            if !k.isEmpty { map[k] = v.isEmpty ? "—" : v }
        }
        let ipVal = map["IP address"] ?? "—"
        let noIP = ipVal == "—" || ipVal.lowercased() == "none"
        // 首行说明配置方式：「DHCP Configuration」/「Manual Configuration」
        let isDHCP = modeLine.uppercased().contains("DHCP")
        var parts: [String] = []
        parts.append("服务：\(service)")
        if isDHCP && noIP {
            // 切到 DHCP 后要过 2~6 秒才拿到租约，这期间 getinfo 根本不输出 IP / 子网掩码 / 路由器 行，
            // 以前直接显示三个「—」，看起来像配置没生效
            parts.append("IP 地址：—（正在获取 DHCP 租约…）")
        } else {
            parts.append("IP 地址：\(ipVal)")
        }
        parts.append("子网掩码：\(map["Subnet mask"] ?? "—")")
        parts.append("路由器：\(map["Router"] ?? "—")")
        if let v6 = map["IPv6 IP address"], !v6.isEmpty, v6.lowercased() != "none" {
            parts.append("IPv6：\(v6)")
        }

        // DNS：先看手动设置，没有就取系统实际在用的（DHCP / 系统解析器）
        let dnsRaw = run("/usr/sbin/networksetup", ["-getdnsservers", service]).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let manual = (dnsRaw.isEmpty || dnsRaw.lowercased().contains("aren't any"))
            ? [] : dnsRaw.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !manual.isEmpty {
            parts.append("DNS（手动）：" + manual.joined(separator: ", "))
        } else {
            let dev = device.isEmpty ? deviceFor(service: service) : device
            let eff = effectiveDNS(device: dev)
            if !eff.list.isEmpty {
                parts.append("DNS（\(eff.source)）：" + eff.list.joined(separator: ", "))
            } else {
                parts.append("DNS：—")
            }
        }

        let pac = pacState(service: service)
        if pac.url.isEmpty {
            parts.append("PAC 自动代理：未设置")
        } else {
            parts.append("PAC 自动代理：\(pac.url)（\(pac.enabled ? "已启用" : "已关闭")）")
        }

        let sdRaw = run("/usr/sbin/networksetup", ["-getsearchdomains", service]).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let sdManual = (sdRaw.isEmpty || sdRaw.lowercased().contains("aren't any"))
            ? [] : sdRaw.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !sdManual.isEmpty {
            parts.append("搜索域（手动）：" + sdManual.joined(separator: ", "))
        } else {
            let dev2 = device.isEmpty ? deviceFor(service: service) : device
            let sdEff = effectiveSearchDomains(device: dev2)
            if !sdEff.list.isEmpty {
                parts.append("搜索域（\(sdEff.source)）：" + sdEff.list.joined(separator: ", "))
            } else {
                parts.append("搜索域：—")
            }
        }
        if isDHCP && noIP {
            var linkDown = false
            if !device.isEmpty {
                let ifc = run("/sbin/ifconfig", [device], timeout: 5).output
                linkDown = ifc.contains("status: inactive")
            }
            parts.append("")
            if linkDown {
                parts.append("⚠️ 网卡当前未连接（网线 / Wi-Fi 断开）。配置已是 DHCP，连接后会自动获取地址。")
            } else {
                parts.append("⏳ 正在等待 DHCP 分配地址，界面会自动刷新，无需手动操作。")
            }
        }
        if device.isEmpty {
            parts.append("")
            parts.append("说明：该服务不是物理网卡（VPN / 虚拟接口），以上是系统里为它保存的配置，不代表链路实际地址。")
        }
        return parts.joined(separator: "\n")
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func applyScript(_ c: NetConfig, service: String, pacURL: String?, useSudo: Bool = false) -> String {
        var lines: [String] = ["#!/bin/sh"]
        let s = shellQuote(service)
        func add(_ cmd: String) { lines.append(useSudo ? "/usr/bin/sudo -n " + cmd : cmd) }

        if c.mode == "dhcp" {
            add("networksetup -setdhcp \(s)")
            if c.dns.isEmpty {
                add("networksetup -setdnsservers \(s) Empty")
            } else {
                add("networksetup -setdnsservers \(s) \(c.dns.joined(separator: " "))")
            }
        } else {
            let ip = c.ip.isEmpty ? "192.168.1.100" : c.ip
            let mask = c.mask.isEmpty ? "255.255.255.0" : c.mask
            if c.gateway.isEmpty {
                // 无网关：用 0.0.0.0 作路由器，正确写入 IP+掩码并生成子网链路路由。
                // 不能用 -setmanualwithdhcprouter（它只填 IP、掩码靠 DHCP 下发），
                // 无 DHCP 时掩码不生效、IP 被当成 /32，导致局域网不通。
                add("networksetup -setmanual \(s) \(shellQuote(ip)) \(shellQuote(mask)) 0.0.0.0")
            } else {
                add("networksetup -setmanual \(s) \(shellQuote(ip)) \(shellQuote(mask)) \(shellQuote(c.gateway))")
            }
            if c.dns.isEmpty {
                add("networksetup -setdnsservers \(s) Empty")
            } else {
                add("networksetup -setdnsservers \(s) \(c.dns.joined(separator: " "))")
            }
        }

        if c.searchDomains.isEmpty {
            add("networksetup -setsearchdomains \(s) Empty")
        } else {
            add("networksetup -setsearchdomains \(s) \(c.searchDomains.joined(separator: " "))")
        }

        if c.pacEnabled, let u = pacURL, !u.isEmpty {
            add("networksetup -setautoproxyurl \(s) \(shellQuote(u))")
            add("networksetup -setautoproxystate \(s) on")
        }
        // 未勾选时不改动系统 PAC，避免切换普通场景时误关已有代理

        return lines.joined(separator: "\n")
    }

    /// 只切换 PAC，不改 IP
    static func pacScript(service: String, url: String?, enable: Bool, useSudo: Bool = false) -> String {
        var lines: [String] = ["#!/bin/sh"]
        let s = shellQuote(service)
        func add(_ cmd: String) { lines.append(useSudo ? "/usr/bin/sudo -n " + cmd : cmd) }
        if enable, let u = url, !u.isEmpty {
            add("networksetup -setautoproxyurl \(s) \(shellQuote(u))")
            add("networksetup -setautoproxystate \(s) on")
        } else {
            add("networksetup -setautoproxystate \(s) off")
        }
        return lines.joined(separator: "\n")
    }

    static func executeScript(_ script: String, useSudo: Bool) -> (ok: Bool, output: String) {
        if useSudo {
            let r = run("/bin/sh", ["-c", script], timeout: 180)
            return (r.code == 0, r.output)
        }
        return runAsAdmin(script)
    }

    static func runAsAdmin(_ script: String) -> (ok: Bool, output: String) {
        let b64 = Data(script.utf8).base64EncodedString()
        let apple = "do shell script \"echo \(b64) | openssl base64 -d -A | /bin/sh\" with administrator privileges"
        let r = run("/usr/bin/osascript", ["-e", apple], timeout: 180)
        return (r.code == 0, r.output)
    }
}

// ==================== 小工具 ====================

func makeLabel(_ text: String, size: CGFloat = 12, bold: Bool = false, color: NSColor = .labelColor) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
    l.textColor = color
    return l
}

func parseList(_ text: String) -> [String] {
    let seps = CharacterSet(charactersIn: ",，;； \n\t")
    return text.components(separatedBy: seps).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

func isValidIPv4(_ s: String) -> Bool {
    let parts = s.split(separator: ".", omittingEmptySubsequences: false)
    if parts.count != 4 { return false }
    for p in parts {
        guard let v = Int(p), v >= 0, v <= 255, !p.isEmpty, p.count <= 3 else { return false }
    }
    return true
}

extension NSAlert {
    static func info(_ text: String, title: String = "提示") {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "好")
        a.runModal()
    }
}

// ==================== PAC 配置管理 ====================

final class PACManagerWindow: NSObject, NSTableViewDataSource, NSTableViewDelegate {

    let win: NSWindow
    let table = NSTableView()
    let nameField = NSTextField()
    let urlField = NSTextField()
    var editingId: String?
    var onDismiss: (() -> Void)?

    override init() {
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
                       styleMask: [.titled], backing: .buffered, defer: false)
        win.title = "PAC 配置管理"
        super.init()

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 480))
        win.contentView = content

        let desc = makeLabel("可以预定义多套 PAC 地址，在主页上随时单独启用或关闭，不影响 IP 设置。", size: 11, color: .secondaryLabelColor)
        desc.frame = NSRect(x: 20, y: 445, width: 720, height: 18)
        content.addSubview(desc)

        let scroll = NSScrollView(frame: NSRect(x: 20, y: 90, width: 420, height: 340))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder

        table.rowHeight = 26
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = false
        table.target = self
        table.doubleAction = #selector(tableDoubleClicked)

        let col1 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        col1.title = "名称"; col1.width = 150
        let col2 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("url"))
        col2.title = "PAC 地址"; col2.width = 250
        table.addTableColumn(col1)
        table.addTableColumn(col2)

        scroll.documentView = table
        content.addSubview(scroll)

        let detailTitle = makeLabel("PAC 配置详情", size: 12, bold: true)
        detailTitle.frame = NSRect(x: 460, y: 410, width: 200, height: 18)
        content.addSubview(detailTitle)

        let nLabel = makeLabel("名称", size: 12)
        nLabel.frame = NSRect(x: 460, y: 378, width: 50, height: 18)
        content.addSubview(nLabel)

        nameField.frame = NSRect(x: 512, y: 372, width: 228, height: 24)
        nameField.font = NSFont.systemFont(ofSize: 13)
        nameField.isBezeled = true
        nameField.bezelStyle = .roundedBezel
        content.addSubview(nameField)

        let uLabel = makeLabel("地址", size: 12)
        uLabel.frame = NSRect(x: 460, y: 338, width: 50, height: 18)
        content.addSubview(uLabel)

        urlField.frame = NSRect(x: 512, y: 332, width: 228, height: 24)
        urlField.font = NSFont.systemFont(ofSize: 13)
        urlField.isBezeled = true
        urlField.bezelStyle = .roundedBezel
        urlField.placeholderString = ""
        content.addSubview(urlField)

        let saveBtn = NSButton(title: "保存修改", target: self, action: #selector(savePressed))
        saveBtn.frame = NSRect(x: 512, y: 284, width: 110, height: 30)
        content.addSubview(saveBtn)

        let hint = makeLabel("选中左侧一项可修改其名称或地址；\n如需新增，点左下角“新增”。", size: 11, color: .secondaryLabelColor)
        hint.frame = NSRect(x: 460, y: 210, width: 280, height: 40)
        hint.lineBreakMode = .byWordWrapping
        hint.maximumNumberOfLines = 0
        hint.usesSingleLineMode = false
        content.addSubview(hint)

        let addBtn = NSButton(title: "新增", target: self, action: #selector(addPressed))
        addBtn.frame = NSRect(x: 20, y: 40, width: 90, height: 32)
        content.addSubview(addBtn)

        let delBtn = NSButton(title: "删除", target: self, action: #selector(deletePressed))
        delBtn.frame = NSRect(x: 118, y: 40, width: 90, height: 32)
        content.addSubview(delBtn)

        let closeBtn = NSButton(title: "关闭", target: self, action: #selector(closePressed))
        closeBtn.frame = NSRect(x: 640, y: 40, width: 100, height: 32)
        closeBtn.keyEquivalent = "\u{1b}"
        content.addSubview(closeBtn)

        win.center()
        reloadTable()
    }

    var list: [PACProfile] { ConfigStore.shared.pacs }

    func reloadTable() {
        table.reloadData()
        if table.selectedRow >= 0 && table.selectedRow < list.count {
            fillFields(list[table.selectedRow])
        } else if !list.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            fillFields(list[0])
        } else {
            editingId = nil
            nameField.stringValue = ""
            urlField.stringValue = ""
        }
    }

    func fillFields(_ p: PACProfile) {
        editingId = p.id
        nameField.stringValue = p.name
        urlField.stringValue = p.url
    }

    func numberOfRows(in tableView: NSTableView) -> Int { list.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let col = tableColumn, row < list.count else { return nil }
        let p = list[row]
        let cellId = NSUserInterfaceItemIdentifier("pac_" + col.identifier.rawValue)
        var tf = tableView.makeView(withIdentifier: cellId, owner: self) as? NSTextField
        if tf == nil {
            tf = NSTextField(labelWithString: "")
            tf!.identifier = cellId
            tf!.font = NSFont.systemFont(ofSize: 12)
            tf!.lineBreakMode = .byTruncatingTail
        }
        tf!.stringValue = col.identifier.rawValue == "name" ? p.name : p.url
        return tf
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        if row >= 0 && row < list.count { fillFields(list[row]) }
    }

    @objc func tableDoubleClicked() {
        let row = table.selectedRow
        if row >= 0 && row < list.count { fillFields(list[row]) }
    }

    @objc func addPressed() {
        editingId = nil
        table.deselectAll(nil)
        nameField.stringValue = "PAC \(list.count + 1)"
        urlField.stringValue = ""
        win.makeFirstResponder(nameField)
    }

    @objc func savePressed() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { NSAlert.info("PAC 名称不能为空"); return }
        if url.isEmpty { NSAlert.info("PAC 地址不能为空"); return }
        let lower = url.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") && !lower.hasPrefix("file://") {
            NSAlert.info("PAC 地址应以 http:// 或 https:// 开头"); return
        }

        var list = ConfigStore.shared.pacs
        if let id = editingId, let idx = list.firstIndex(where: { $0.id == id }) {
            list[idx].name = name
            list[idx].url = url
            ConfigStore.shared.pacs = list
            reloadTable()
        } else {
            let p = PACProfile(name: name, url: url)
            list.append(p)
            ConfigStore.shared.pacs = list
            table.reloadData()
            if let idx = ConfigStore.shared.pacs.firstIndex(where: { $0.id == p.id }) {
                table.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
                fillFields(ConfigStore.shared.pacs[idx])
            }
        }
    }

    @objc func deletePressed() {
        let row = table.selectedRow
        guard row >= 0 && row < list.count else { NSAlert.info("请先选择一个 PAC 配置"); return }
        let target = list[row]
        let a = NSAlert()
        a.messageText = "删除 PAC 配置「\(target.name)」？"
        a.informativeText = "引用它的场景会自动取消 PAC。"
        a.addButton(withTitle: "删除")
        a.addButton(withTitle: "取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }

        var list = ConfigStore.shared.pacs
        list.removeAll { $0.id == target.id }
        ConfigStore.shared.pacs = list

        var configs = ConfigStore.shared.configs
        var settings = ConfigStore.shared.settings
        for i in configs.indices where configs[i].pacId == target.id {
            configs[i].pacId = ""
            configs[i].pacEnabled = false
        }
        if settings.pacId == target.id {
            settings.pacId = ""
            settings.pacEnabled = false
        }
        ConfigStore.shared.data.configs = configs
        ConfigStore.shared.data.settings = settings
        ConfigStore.shared.save()

        reloadTable()
        NotificationCenter.default.post(name: .init("configsChanged"), object: nil)
    }

    @objc func closePressed() {
        if let parent = win.sheetParent { parent.endSheet(win) }
        win.orderOut(nil)
        onDismiss?()
    }

    func present(asSheetOf parent: NSWindow, onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        parent.beginSheet(win) { _ in }
    }
}

// ==================== 场景编辑 ====================

final class ConfigEditor: NSObject {
    let win: NSWindow
    var config: NetConfig
    var onDone: ((NetConfig?) -> Void)?

    let nameField = NSTextField()
    let modePopup = NSPopUpButton()
    let ipField = NSTextField()
    let maskField = NSTextField()
    let gwField = NSTextField()
    let dnsField = NSTextField()
    let sdField = NSTextField()
    let pacPopup = NSPopUpButton()
    let pacCheck = NSButton(checkboxWithTitle: "应用此场景时启用 PAC 自动代理", target: nil, action: nil)
    var staticViews: [NSView] = []

    init(config: NetConfig) {
        self.config = config
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 470),
                       styleMask: [.titled], backing: .buffered, defer: false)
        win.title = "编辑场景配置"
        super.init()

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 470))
        win.contentView = content

        nameField.stringValue = config.name
        ipField.stringValue = config.ip
        maskField.stringValue = config.mask.isEmpty ? "255.255.255.0" : config.mask
        gwField.stringValue = config.gateway
        dnsField.stringValue = config.dns.joined(separator: ", ")
        sdField.stringValue = config.searchDomains.joined(separator: ", ")
        dnsField.placeholderString = "多个用逗号分隔，如 8.8.8.8, 1.1.1.1"
        sdField.placeholderString = "如 corp.local、example.com"

        modePopup.addItems(withTitles: ["自动获取 IP（DHCP）", "手动设置 IP（静态）"])
        modePopup.selectItem(at: config.mode == "static" ? 1 : 0)
        modePopup.target = self
        modePopup.action = #selector(modeChanged)

        pacPopup.addItem(withTitle: "（不指定 PAC）")
        for p in ConfigStore.shared.pacs { pacPopup.addItem(withTitle: p.name) }
        if let idx = ConfigStore.shared.pacs.firstIndex(where: { $0.id == config.pacId }) {
            pacPopup.selectItem(at: idx + 1)
        } else {
            pacPopup.selectItem(at: 0)
        }

        pacCheck.state = config.pacEnabled ? .on : .off
        staticViews = [ipField, maskField, gwField]

        var rows: [(String, NSView)] = []
        rows.append(("配置名称", nameField))
        rows.append(("获取方式", modePopup))
        rows.append(("IP 地址", ipField))
        rows.append(("子网掩码", maskField))
        rows.append(("网关", gwField))
        rows.append(("DNS", dnsField))
        rows.append(("搜索域", sdField))
        rows.append(("PAC 配置", pacPopup))

        var y = 470 - 34
        for (title, view) in rows {
            let l = makeLabel(title, size: 12)
            l.alignment = .right
            l.frame = NSRect(x: 14, y: y + 3, width: 92, height: 20)
            content.addSubview(l)

            if let f = view as? NSTextField {
                f.frame = NSRect(x: 118, y: y, width: 452, height: 26)
                f.font = NSFont.systemFont(ofSize: 13)
                f.isBezeled = true
                f.bezelStyle = .roundedBezel
            } else if let p = view as? NSPopUpButton {
                p.frame = NSRect(x: 118, y: y - 2, width: 452, height: 28)
            }
            content.addSubview(view)
            y -= 34
        }

        pacCheck.frame = NSRect(x: 118, y: y, width: 340, height: 24)
        content.addSubview(pacCheck)

        let hint = makeLabel("PAC 在主页「管理 PAC…」里统一维护，可预定义多套。\n不勾选时，应用此场景不会改动系统当前 PAC。", size: 11, color: .secondaryLabelColor)
        hint.frame = NSRect(x: 118, y: 112, width: 470, height: 40)
        hint.lineBreakMode = .byWordWrapping
        hint.maximumNumberOfLines = 0
        hint.usesSingleLineMode = false
        content.addSubview(hint)

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelPressed))
        cancel.frame = NSRect(x: 380, y: 16, width: 90, height: 30)
        cancel.keyEquivalent = "\u{1b}"
        content.addSubview(cancel)

        let save = NSButton(title: "保存", target: self, action: #selector(savePressed))
        save.frame = NSRect(x: 480, y: 16, width: 90, height: 30)
        save.keyEquivalent = "\r"
        content.addSubview(save)

        updateEnabled()
        win.center()
    }

    @objc func modeChanged() { updateEnabled() }

    func updateEnabled() {
        let isStatic = modePopup.indexOfSelectedItem == 1
        for v in staticViews { (v as? NSTextField)?.isEnabled = isStatic }
    }

    @objc func cancelPressed() { finish(nil) }

    @objc func savePressed() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { NSAlert.info("配置名称不能为空"); return }

        let isStatic = modePopup.indexOfSelectedItem == 1
        if isStatic {
            if !isValidIPv4(ipField.stringValue.trimmingCharacters(in: .whitespaces)) {
                NSAlert.info("IP 地址格式不正确（应形如 192.168.1.100）"); return
            }
            if !isValidIPv4(maskField.stringValue.trimmingCharacters(in: .whitespaces)) {
                NSAlert.info("子网掩码格式不正确（应形如 255.255.255.0）"); return
            }
            let gw = gwField.stringValue.trimmingCharacters(in: .whitespaces)
            if !gw.isEmpty && !isValidIPv4(gw) {
                NSAlert.info("网关格式不正确（应形如 192.168.1.1）"); return
            }
        }

        if pacCheck.state == .on && pacPopup.indexOfSelectedItem <= 0 {
            NSAlert.info("已勾选启用 PAC，但还没有选择 PAC 配置。\n请先在主页「管理 PAC…」中添加并选择。"); return
        }

        var c = config
        c.name = name
        c.mode = isStatic ? "static" : "dhcp"
        c.ip = ipField.stringValue.trimmingCharacters(in: .whitespaces)
        c.mask = maskField.stringValue.trimmingCharacters(in: .whitespaces)
        c.gateway = gwField.stringValue.trimmingCharacters(in: .whitespaces)
        c.dns = parseList(dnsField.stringValue)
        c.searchDomains = parseList(sdField.stringValue)
        c.pacEnabled = pacCheck.state == .on
        let sel = pacPopup.indexOfSelectedItem
        c.pacId = sel <= 0 ? "" : ConfigStore.shared.pacs[sel - 1].id
        finish(c)
    }

    func finish(_ c: NetConfig?) {
        if let parent = win.sheetParent { parent.endSheet(win) }
        win.orderOut(nil)
        if let c = c {
            config = c
            onDone?(c)
        }
    }
}

// ==================== SSH 配置管理 ====================

/// ~/.ssh/config 里的一个具体 Host 块；通配块（Host * / Match）不进列表，原样保留在文件里
final class SSHEntry {
    var aliases = ""
    var hostName = ""
    var port = ""
    var user = ""
    var identity = ""
    var extra: [String] = []

    func aliasList() -> [String] {
        return aliases.split(separator: " ").map { String($0) }
    }

    /// 记录原文件里各指令的先后顺序，写回时按原顺序输出，尽量不产生无意义的差异
    var order: [String] = []

    func render() -> [String] {
        var out = ["Host " + aliases]
        var keys = order
        for (k, v) in [("hostname", hostName), ("port", port), ("user", user), ("identityfile", identity)] {
            if !v.isEmpty && !keys.contains(k) { keys.append(k) }
        }
        for k in keys {
            switch k {
            case "hostname": if !hostName.isEmpty { out.append("    HostName " + hostName) }
            case "port": if !port.isEmpty { out.append("    Port " + port) }
            case "user": if !user.isEmpty { out.append("    User " + user) }
            case "identityfile": if !identity.isEmpty { out.append("    IdentityFile " + identity) }
            default: break
            }
        }
        out.append(contentsOf: extra)
        return out
    }
}

/// 直接读写 ~/.ssh/config：保留文件里其他所有行（全局指令、注释、通配块），只重写被编辑的 Host 块
final class SSHConfig {
    static let shared = SSHConfig()

    private enum Chunk {
        case raw([String])
        case host(SSHEntry)
    }

    private var chunks: [Chunk] = []
    private(set) var loadError = ""

    /// 自检时可指向临时文件
    var overridePath: String?

    var filePath: String {
        if let p = overridePath { return p }
        return (NSHomeDirectory() as NSString).appendingPathComponent(".ssh/config")
    }

    var entries: [SSHEntry] {
        var out: [SSHEntry] = []
        for c in chunks {
            if case .host(let e) = c { out.append(e) }
        }
        return out
    }

    // ---------- 读取 ----------

    func load() {
        chunks = []
        loadError = ""
        guard let text = try? String(contentsOfFile: filePath, encoding: .utf8) else {
            return  // 文件不存在：从空开始
        }
        parse(text)
    }

    private func parse(_ text: String) {
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }

        var pending: [String] = []      // 全局区（首个 Host 之前 / Host 之间）
        var rawHost: [String] = []      // 通配块，整块原样保留
        var cur: SSHEntry?

        func flushPending() {
            if !pending.isEmpty { chunks.append(.raw(pending)); pending = [] }
        }
        func flushHost() {
            if let e = cur { chunks.append(.host(e)); cur = nil }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let key = SSHConfig.keyword(trimmed)

            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                if !rawHost.isEmpty {
                    rawHost.append(line)
                } else if trimmed.hasPrefix("#") && cur != nil {
                    // Host 块之后的注释视为“下一块的开头注释”，不绑在当前块里，避免删块时误删注释
                    flushHost()
                    pending.append(line)
                } else if cur != nil {
                    cur!.extra.append(line)
                } else {
                    pending.append(line)
                }
                continue
            }

            if key == "host" || key == "match" {
                // 上一个块是通配块时先收尾，避免把后面所有内容都吞掉
                if !rawHost.isEmpty {
                    chunks.append(.raw(rawHost))
                    rawHost = []
                }
                flushPending()
                flushHost()
                let value = SSHConfig.value(trimmed)
                if key == "match" || value.contains("*") || value.contains("?") || value.isEmpty {
                    rawHost = [line]
                } else {
                    let e = SSHEntry()
                    e.aliases = value
                    cur = e
                }
                continue
            }

            if !rawHost.isEmpty { rawHost.append(line); continue }

            if let e = cur {
                switch key {
                case "hostname":
                    if e.hostName.isEmpty { e.hostName = SSHConfig.value(trimmed); e.order.append(key) } else { e.extra.append(line) }
                case "port":
                    if e.port.isEmpty { e.port = SSHConfig.value(trimmed); e.order.append(key) } else { e.extra.append(line) }
                case "user":
                    if e.user.isEmpty { e.user = SSHConfig.value(trimmed); e.order.append(key) } else { e.extra.append(line) }
                case "identityfile":
                    if e.identity.isEmpty { e.identity = SSHConfig.value(trimmed); e.order.append(key) } else { e.extra.append(line) }
                default: e.extra.append(line)
                }
            } else {
                pending.append(line)
            }
        }

        flushPending()
        if !rawHost.isEmpty { chunks.append(.raw(rawHost)); rawHost = [] }
        flushHost()
    }

    private static func keyword(_ trimmed: String) -> String {
        guard let r = trimmed.rangeOfCharacter(from: .whitespaces) else { return trimmed.lowercased() }
        return String(trimmed[trimmed.startIndex..<r.lowerBound]).lowercased()
    }

    private static func value(_ trimmed: String) -> String {
        guard let r = trimmed.rangeOfCharacter(from: .whitespaces) else { return "" }
        return String(trimmed[r.upperBound...]).trimmingCharacters(in: .whitespaces)
    }

    // ---------- 组装 / 写入 ----------

    func renderedText() -> String {
        var out: [String] = []
        for c in chunks {
            switch c {
            case .raw(let lines): out.append(contentsOf: lines)
            case .host(let e): out.append(contentsOf: e.render())
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    func append(_ e: SSHEntry) {
        // 前面补一个空行，保持块之间留白
        if !chunks.isEmpty { chunks.append(.raw([""])) }
        chunks.append(.host(e))
    }

    func remove(_ e: SSHEntry) {
        chunks.removeAll { c in
            if case .host(let x) = c { return x === e }
            return false
        }
    }

    func save() -> (ok: Bool, message: String) {
        let fm = FileManager.default
        let dir = (filePath as NSString).deletingLastPathComponent
        do {
            if !fm.fileExists(atPath: dir) {
                try fm.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                       attributes: [.posixPermissions: 0o700])
            }
            if fm.fileExists(atPath: filePath) {
                let backup = filePath + ".bak"
                if fm.fileExists(atPath: backup) { try? fm.removeItem(atPath: backup) }
                try? fm.copyItem(atPath: filePath, toPath: backup)
            }
            try renderedText().write(toFile: filePath, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: filePath)
            load()
            return (true, "已写入 \(filePath)（原文件备份为 config.bak），共 \(entries.count) 条 Host")
        } catch {
            return (false, "写入失败：\(error.localizedDescription)")
        }
    }

    /// 解析任意一段配置文本（config.d 导入时用）
    static func parseEntries(_ text: String) -> [SSHEntry] {
        let tmp = SSHConfig()
        tmp.parse(text)
        return tmp.entries
    }

    // ---------- 验证 ----------

    struct Resolved {
        var code: Int32 = -1
        var hostName = ""
        var user = ""
        var port = ""
        var identity = ""
    }

    /// 用 ssh -G 让 ssh 自己解析一遍，确认别名真的命中
    func resolve(alias: String) -> Resolved {
        var r = Resolved()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        p.arguments = ["-G", "-F", filePath, alias]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return r }
        p.waitUntilExit()
        r.code = p.terminationStatus
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        for line in out.components(separatedBy: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            let k = parts[0].lowercased()
            let v = String(parts[1]).trimmingCharacters(in: .whitespaces)
            switch k {
            case "hostname": if r.hostName.isEmpty { r.hostName = v }
            case "user": if r.user.isEmpty { r.user = v }
            case "port": if r.port.isEmpty { r.port = v }
            case "identityfile": if r.identity.isEmpty { r.identity = v }
            default: break
            }
        }
        return r
    }

    func verifyText(alias: String) -> String {
        let r = resolve(alias: alias)
        var lines: [String] = []
        lines.append("ssh -G \(alias)  →  退出码 \(r.code)")
        lines.append("实际解析：\(r.user.isEmpty ? "(默认用户)" : r.user)@\(r.hostName.isEmpty ? "(空)" : r.hostName):\(r.port)")
        if !r.identity.isEmpty && r.identity != "~/.ssh/id_rsa" {
            lines.append("密钥：\(r.identity)")
        }
        if r.hostName.isEmpty || r.hostName == alias {
            lines.append("结论：别名未命中任何 Host 规则，ssh \(alias) 会把 \(alias) 当主机名解析。")
        } else {
            lines.append("结论：配置已生效，终端里直接执行 ssh \(alias) 即可登录。")
        }
        return lines.joined(separator: "\n")
    }
}

/// 密码只存本机（Application Support，600），不写进 ~/.ssh/config
/// 生成 SSH_ASKPASS 帮手：密码放在本机 600 文件，ssh 无 tty 时由它回答密码
enum SSHAskpass {
    static func dir() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("IP切换器/askpass", isDirectory: true)
    }

    /// 组装 Terminal 里要执行的命令（有密码则挂 askpass，无则普通 ssh）
    static func launchCommand(alias: String, password: String) -> (cmd: String, auto: Bool) {
        // 只有空白/空串才算“没配密码”，其余原样使用（避免误伤含空格的密码）
        if password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ("ssh " + alias, false)
        }
        guard let sh = prepare(password: password) else { return ("ssh " + alias, false) }
        let cmd = "export SSH_ASKPASS='" + sh + "'; export SSH_ASKPASS_REQUIRE=force; "
            + "ssh -o NumberOfPasswordPrompts=1 " + alias
        return (cmd, true)
    }

    static func prepare(password: String) -> String? {
        let fm = FileManager.default
        let d = dir()
        do {
            if !fm.fileExists(atPath: d.path) {
                try fm.createDirectory(at: d, withIntermediateDirectories: true,
                                       attributes: [.posixPermissions: 0o700])
            } else {
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: d.path)
            }
            let pwURL = d.appendingPathComponent("pw.txt")
            try password.write(to: pwURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pwURL.path)
            let shURL = d.appendingPathComponent("askpass.sh")
            let script = "#!/bin/sh\n" + "cat \"" + pwURL.path + "\"\n"
            try script.write(to: shURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shURL.path)
            return shURL.path
        } catch {
            return nil
        }
    }
}

final class SSHPasswordStore {
    static let shared = SSHPasswordStore()

    static func makeForTest(path: String) -> SSHPasswordStore { SSHPasswordStore(path: path) }

    private var map: [String: String] = [:]
    private let fileURL: URL

    private init(path: String? = nil) {
        let fm = FileManager.default
        if let p = path {
            fileURL = URL(fileURLWithPath: p)
        } else {
            let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("IP切换器", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            fileURL = dir.appendingPathComponent("ssh_passwords.json")
        }
        if let data = try? Data(contentsOf: fileURL),
           let obj = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: String] {
            map = obj
        }
    }

    func password(for alias: String) -> String? {
        let v = map[alias.lowercased()]
        return (v?.isEmpty ?? true) ? nil : v
    }

    func set(_ pw: String, for alias: String) {
        let key = alias.lowercased()
        if pw.isEmpty { map.removeValue(forKey: key) } else { map[key] = pw }
        save()
    }

    func remove(alias: String) {
        map.removeValue(forKey: alias.lowercased())
        save()
    }

    private func save() {
        let data = (try? JSONSerialization.data(withJSONObject: map, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

// ==================== SSH 配置管理器 ====================

final class SSHManagerWindow: NSObject, NSTableViewDataSource, NSTableViewDelegate {

    let win: NSWindow
    let table = NSTableView()
    var editing: SSHEntry?

    let aliasField = NSTextField()
    let hostField = NSTextField()
    let portField = NSTextField()
    let userField = NSTextField()
    let identityField = NSTextField()
    let passwordField = NSSecureTextField()
    let extraView = NSTextView()
    let statusView = NSTextView()
    var extraScroll: NSScrollView!
    var loginBtn: NSButton!

    override init() {
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 620),
                       styleMask: [.titled, .closable, .resizable],
                       backing: .buffered, defer: false)
        win.title = "SSH 配置管理"
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 820, height: 580)
        super.init()

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 880, height: 620))
        win.contentView = content

        let desc = makeLabel("管理 ~/.ssh/config：保存即写入文件，终端里 ssh 103 这类别名立刻可用。其他指令与注释原样保留。",
                             size: 11, color: .secondaryLabelColor)
        desc.frame = NSRect(x: 20, y: 592, width: 840, height: 18)
        content.addSubview(desc)

        // ---------- 左：Host 列表 ----------
        let scroll = NSScrollView(frame: NSRect(x: 20, y: 150, width: 430, height: 432))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder

        table.rowHeight = 24
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = false

        let cols: [(String, String, CGFloat)] = [("alias", "别名", 110), ("host", "主机", 140),
                                                ("user", "用户", 78), ("port", "端口", 62)]
        for (id, title, w) in cols {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = w
            table.addTableColumn(c)
        }
        scroll.documentView = table
        content.addSubview(scroll)

        let pathLabel = makeLabel("文件：~/.ssh/config", size: 11, color: .secondaryLabelColor)
        pathLabel.frame = NSRect(x: 22, y: 126, width: 200, height: 16)
        content.addSubview(pathLabel)

        // ---------- 右：详情 ----------
        let formX: CGFloat = 470
        let fieldX: CGFloat = 530
        let fieldW: CGFloat = 320

        let aliasLabel = makeLabel("别名", size: 12)
        aliasLabel.frame = NSRect(x: formX, y: 553, width: 56, height: 18)
        content.addSubview(aliasLabel)

        aliasField.frame = NSRect(x: fieldX, y: 547, width: fieldW, height: 24)
        aliasField.font = NSFont.systemFont(ofSize: 13)
        aliasField.bezelStyle = .roundedBezel
        aliasField.placeholderString = "如 103，多个用空格分隔"
        content.addSubview(aliasField)

        let hostLabel = makeLabel("主机", size: 12)
        hostLabel.frame = NSRect(x: formX, y: 515, width: 56, height: 18)
        content.addSubview(hostLabel)

        hostField.frame = NSRect(x: fieldX, y: 509, width: fieldW, height: 24)
        hostField.font = NSFont.systemFont(ofSize: 13)
        hostField.bezelStyle = .roundedBezel
        hostField.placeholderString = "IP 或域名，如 10.7.7.103"
        content.addSubview(hostField)

        let portLabel = makeLabel("端口", size: 12)
        portLabel.frame = NSRect(x: formX, y: 477, width: 36, height: 18)
        content.addSubview(portLabel)

        portField.frame = NSRect(x: 508, y: 471, width: 84, height: 24)
        portField.font = NSFont.systemFont(ofSize: 13)
        portField.bezelStyle = .roundedBezel
        portField.placeholderString = "22"
        content.addSubview(portField)

        let userLabel = makeLabel("用户", size: 12)
        userLabel.frame = NSRect(x: 604, y: 477, width: 36, height: 18)
        content.addSubview(userLabel)

        userField.frame = NSRect(x: 644, y: 471, width: 206, height: 24)
        userField.font = NSFont.systemFont(ofSize: 13)
        userField.bezelStyle = .roundedBezel
        userField.placeholderString = "lindong"
        content.addSubview(userField)

        let idLabel = makeLabel("密钥", size: 12)
        idLabel.frame = NSRect(x: formX, y: 439, width: 56, height: 18)
        content.addSubview(idLabel)

        identityField.frame = NSRect(x: fieldX, y: 433, width: fieldW, height: 24)
        identityField.font = NSFont.systemFont(ofSize: 13)
        identityField.bezelStyle = .roundedBezel
        identityField.placeholderString = "~/.ssh/id_ed25519（可留空）"
        content.addSubview(identityField)

        let pwLabel = makeLabel("密码", size: 12)
        pwLabel.frame = NSRect(x: formX, y: 401, width: 56, height: 18)
        content.addSubview(pwLabel)

        passwordField.frame = NSRect(x: fieldX, y: 395, width: fieldW, height: 24)
        passwordField.font = NSFont.systemFont(ofSize: 13)
        passwordField.bezelStyle = .roundedBezel
        passwordField.placeholderString = "仅存本机（600），不写入 ssh 配置；留空则不保存"
        content.addSubview(passwordField)

        let extraLabel = makeLabel("其他选项", size: 12)
        extraLabel.frame = NSRect(x: formX, y: 365, width: 100, height: 18)
        content.addSubview(extraLabel)

        let extraHint = makeLabel("每行一条 SSH 指令，可留空", size: 11, color: .secondaryLabelColor)
        extraHint.frame = NSRect(x: 574, y: 365, width: 286, height: 16)
        content.addSubview(extraHint)

        extraScroll = NSScrollView(frame: NSRect(x: formX, y: 210, width: 390, height: 148))
        extraScroll.hasVerticalScroller = true
        extraScroll.autohidesScrollers = true
        extraScroll.borderType = .bezelBorder
        extraView.isRichText = false
        extraView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        extraView.textContainerInset = NSSize(width: 5, height: 6)
        extraView.autoresizingMask = [.width, .height]
        extraView.frame = NSRect(x: 0, y: 0, width: 390, height: 148)
        extraScroll.documentView = extraView
        content.addSubview(extraScroll)

        let saveBtn = NSButton(title: "保存修改", target: self, action: #selector(savePressed))
        saveBtn.frame = NSRect(x: 470, y: 174, width: 100, height: 30)
        saveBtn.keyEquivalent = "\r"
        content.addSubview(saveBtn)

        let addBtn = NSButton(title: "新增", target: self, action: #selector(addPressed))
        addBtn.frame = NSRect(x: 578, y: 174, width: 78, height: 30)
        content.addSubview(addBtn)

        let delBtn = NSButton(title: "删除", target: self, action: #selector(deletePressed))
        delBtn.frame = NSRect(x: 664, y: 174, width: 74, height: 30)
        content.addSubview(delBtn)

        let verifyBtn = NSButton(title: "验证配置", target: self, action: #selector(verifyPressed))
        verifyBtn.frame = NSRect(x: 746, y: 174, width: 110, height: 30)
        content.addSubview(verifyBtn)

        loginBtn = NSButton(title: "在终端登录", target: self, action: #selector(loginPressed))
        loginBtn.frame = NSRect(x: 470, y: 132, width: 100, height: 30)
        loginBtn.bezelColor = NSColor.controlAccentColor
        loginBtn.contentTintColor = .white
        content.addSubview(loginBtn)

        let probeBtn = NSButton(title: "测试连通性", target: self, action: #selector(probePressed))
        probeBtn.frame = NSRect(x: 578, y: 132, width: 104, height: 30)
        content.addSubview(probeBtn)

        let openBtn = NSButton(title: "打开配置", target: self, action: #selector(openFilePressed))
        openBtn.frame = NSRect(x: 690, y: 132, width: 104, height: 30)
        content.addSubview(openBtn)

        let closeBtn = NSButton(title: "关闭", target: self, action: #selector(closePressed))
        closeBtn.frame = NSRect(x: 802, y: 132, width: 54, height: 30)
        closeBtn.keyEquivalent = "\u{1b}"
        content.addSubview(closeBtn)

        // config.d 导入（放在列表下方）
        let importBtn = NSButton(title: "导入 config.d", target: self, action: #selector(importConfigDPressed))
        importBtn.frame = NSRect(x: 232, y: 120, width: 130, height: 24)
        importBtn.bezelStyle = .rounded
        importBtn.font = NSFont.systemFont(ofSize: 11)
        content.addSubview(importBtn)

        // ---------- 底部：结果 ----------
        let box = NSBox(frame: NSRect(x: 20, y: 24, width: 840, height: 96))
        box.boxType = .custom
        box.cornerRadius = 6
        box.fillColor = NSColor.controlBackgroundColor
        box.borderColor = NSColor.separatorColor
        box.borderWidth = 1
        box.titlePosition = .noTitle
        content.addSubview(box)

        let statusScroll = NSScrollView(frame: NSRect(x: 8, y: 8, width: 824, height: 80))
        statusScroll.hasVerticalScroller = true
        statusScroll.drawsBackground = false
        statusScroll.borderType = .noBorder
        statusView.isEditable = false
        statusView.isSelectable = true
        statusView.drawsBackground = false
        statusView.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        statusView.textContainerInset = NSSize(width: 4, height: 4)
        statusView.autoresizingMask = [.width, .height]
        statusView.frame = NSRect(x: 0, y: 0, width: 824, height: 80)
        statusView.string = "选择左侧一行查看，或点“新增”创建一条 Host。保存后会自动用 ssh -G 验证解析结果。"
        statusScroll.documentView = statusView
        box.contentView?.addSubview(statusScroll)

        win.center()
        reloadData()
    }

    // ---------- 数据 ----------

    var list: [SSHEntry] { return SSHConfig.shared.entries }

    func reloadData() {
        SSHConfig.shared.load()
        table.reloadData()
        let items = list
        if let e = editing, let idx = items.firstIndex(where: { $0 === e }) {
            table.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            fillFields(e)
        } else if !items.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            editing = items[0]
            fillFields(items[0])
        } else {
            editing = nil
            clearFields()
        }
    }

    func clearFields() {
        aliasField.stringValue = ""
        hostField.stringValue = ""
        portField.stringValue = ""
        userField.stringValue = ""
        identityField.stringValue = ""
        passwordField.stringValue = ""
        extraView.string = ""
    }

    func fillFields(_ e: SSHEntry) {
        aliasField.stringValue = e.aliases
        hostField.stringValue = e.hostName
        portField.stringValue = e.port
        userField.stringValue = e.user
        identityField.stringValue = e.identity
        let firstAlias = e.aliasList().first ?? e.aliases
        passwordField.stringValue = SSHPasswordStore.shared.password(for: firstAlias) ?? ""
        extraView.string = e.extra.joined(separator: "\n")
    }

    func setStatus(_ t: String) {
        statusView.string = t
    }

    func show() {
        win.makeKeyAndOrderFront(nil)
        reloadData()
        NSApp.activate(ignoringOtherApps: true)
    }

    // ---------- 表格 ----------

    func numberOfRows(in tableView: NSTableView) -> Int { return list.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let col = tableColumn else { return nil }
        let items = list
        guard row < items.count else { return nil }
        let e = items[row]
        let cellId = NSUserInterfaceItemIdentifier("ssh_" + col.identifier.rawValue)
        var tf = tableView.makeView(withIdentifier: cellId, owner: self) as? NSTextField
        if tf == nil {
            tf = NSTextField(labelWithString: "")
            tf!.identifier = cellId
            tf!.font = NSFont.systemFont(ofSize: 12)
            tf!.lineBreakMode = .byTruncatingTail
        }
        switch col.identifier.rawValue {
        case "alias": tf!.stringValue = e.aliases
        case "host": tf!.stringValue = e.hostName
        case "user": tf!.stringValue = e.user.isEmpty ? "—" : e.user
        case "port": tf!.stringValue = e.port.isEmpty ? "22" : e.port
        default: tf!.stringValue = ""
        }
        return tf
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        let items = list
        guard row >= 0 && row < items.count else { return }
        editing = items[row]
        fillFields(items[row])
    }

    // ---------- 动作 ----------

    @objc func addPressed() {
        editing = nil
        table.deselectAll(nil)
        clearFields()
        aliasField.stringValue = ""
        setStatus("新增一条：填入别名与主机后点“保存修改”，会追加到 ~/.ssh/config 末尾。")
        win.makeFirstResponder(aliasField)
    }

    @objc func savePressed() {
        // 先结束正在编辑的输入框，确保取到的是用户刚敲进去的值
        win.makeFirstResponder(nil)
        let alias = aliasField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = hostField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = portField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = userField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let identity = identityField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        if alias.isEmpty { NSAlert.info("别名不能为空，例如 103"); return }
        if alias.contains(" ") && alias.split(separator: " ").isEmpty { NSAlert.info("别名格式不对"); return }
        if host.isEmpty { NSAlert.info("主机不能为空，例如 10.7.7.103"); return }
        if !port.isEmpty {
            guard let p = Int(port), p > 0 && p < 65536 else { NSAlert.info("端口应为 1–65535 的数字"); return }
        }

        // 别名冲突检查（通配块不在列表里，不会误判）
        let own = alias.split(separator: " ").map { String($0) }
        for other in list where other !== editing {
            let exist = Set(other.aliasList())
            for a in own where exist.contains(a) {
                NSAlert.info("别名 \(a) 已被另一条「\(other.aliases)」占用，请换一个。")
                return
            }
        }

        let target: SSHEntry
        if let e = editing {
            target = e
        } else {
            target = SSHEntry()
        }
        let oldAliases = target.aliasList()
        target.aliases = alias
        target.hostName = host
        target.port = port
        target.user = user
        target.identity = identity
        target.extra = extraView.string.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        let isNew = editing == nil
        if isNew { SSHConfig.shared.append(target) }
        editing = target

        // 密码：只存本机，不写 ssh 配置；改名后清掉旧别名的记录
        let pw = passwordField.stringValue
        for old in oldAliases where !own.contains(old) {
            SSHPasswordStore.shared.remove(alias: old)
        }
        SSHPasswordStore.shared.set(pw, for: own[0])

        let r = SSHConfig.shared.save()
        if !r.ok {
            setStatus(r.message)
            NSAlert.info(r.message, title: "保存失败")
            return
        }

        table.reloadData()
        if let idx = list.firstIndex(where: { $0 === target }) {
            table.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        }
        fillFields(target)
        setStatus(r.message + "\n" + SSHConfig.shared.verifyText(alias: own[0]))
    }

    @objc func deletePressed() {
        guard let e = editing else { NSAlert.info("请先选择一条 Host"); return }
        let a = NSAlert()
        a.messageText = "从 ~/.ssh/config 删除「\(e.aliases)」？"
        a.informativeText = "只删除这一个 Host 块，其他配置不受影响；原文件会保留 config.bak 备份。"
        a.addButton(withTitle: "删除")
        a.addButton(withTitle: "取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }

        SSHConfig.shared.remove(e)
        for a in e.aliasList() { SSHPasswordStore.shared.remove(alias: a) }
        let r = SSHConfig.shared.save()
        editing = nil
        table.reloadData()
        if !list.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            editing = list[0]
            fillFields(list[0])
        } else {
            clearFields()
        }
        setStatus(r.message)
    }

    @objc func verifyPressed() {
        win.makeFirstResponder(nil)
        let alias = aliasField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ").map(String.init).first ?? ""
        if alias.isEmpty { NSAlert.info("先填一个别名再验证"); return }
        setStatus("正在让 ssh 解析 \(alias)…")
        DispatchQueue.global().async {
            let text = SSHConfig.shared.verifyText(alias: alias)
            DispatchQueue.main.async { self.setStatus(text) }
        }
    }

    @objc func probePressed() {
        win.makeFirstResponder(nil)
        let host = hostField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var portNum = Int32(22)
        if let p = Int32(portField.stringValue.trimmingCharacters(in: .whitespaces)), p > 0 { portNum = p }
        if host.isEmpty { NSAlert.info("先填主机地址再测试"); return }
        setStatus("正在连接 \(host):\(portNum)…")
        DispatchQueue.global().async {
            let r = NetTool.tcpProbe(host: host, port: portNum, timeoutMs: 3000)
            var text = r.ok ? "TCP \(host):\(portNum) 可达，握手 \(String(format: "%.0f", r.ms)) ms" : "TCP \(host):\(portNum) 不可达（\(r.msg)）"
            text += "\n提示：端口通不代表 SSH 一定能登录，账号/密钥问题会在 ssh 连接时报出来。"
            DispatchQueue.main.async { self.setStatus(text) }
        }
    }

    // ---------- 在终端登录 / 导入 config.d ----------

    /// 跑一段 AppleScript，返回错误描述（nil 表示成功）
    func runScript(_ src: String) -> String? {
        var e: NSDictionary?
        guard let script = NSAppleScript(source: src) else { return "无法生成脚本" }
        _ = script.executeAndReturnError(&e)
        if let e = e {
            let num = e[NSAppleScript.errorNumber] as? Int ?? 0
            let msg = e[NSAppleScript.errorMessage] as? String ?? "\(e)"
            return "(\(num)) \(msg)"
        }
        return nil
    }

    /// 打开终端：优先 iTerm（已安装时），没有才用系统 Terminal
    /// 返回 (用了哪个, 错误信息)
    func openTerminal(command: String) -> (name: String, error: String?) {
        let esc = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        var lastError: String?

        if let itermURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.googlecode.iterm2") {
            // 只有 iTerm 没在跑时才先拉起来（在跑的话直接建窗口，免得白开一个空窗口）
            if NSRunningApplication.runningApplications(withBundleIdentifier: "com.googlecode.iterm2").isEmpty {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                let sem = DispatchSemaphore(value: 0)
                NSWorkspace.shared.openApplication(at: itermURL, configuration: cfg) { _, _ in sem.signal() }
                _ = sem.wait(timeout: .now() + 2)
            }

            let src = "tell application \"iTerm\"\nactivate\nset w to (create window with default profile)\n"
                + "set s to current session of w\ntell s to write text \"" + esc + "\"\nend tell"
            if let err = runScript(src) {
                lastError = "iTerm：" + err
            } else {
                return ("iTerm", nil)
            }
        }

        let tsrc = "tell application \"Terminal\"\nactivate\ndo script \"" + esc + "\"\nend tell"
        if let err = runScript(tsrc) {
            let joined = [lastError, "Terminal：" + err].compactMap { $0 }.joined(separator: "\n")
            return ("终端", joined)
        }
        return ("终端", lastError)
    }

    @objc func loginPressed() {
        win.makeFirstResponder(nil)
        let alias = aliasField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ").map(String.init).first ?? ""
        if alias.isEmpty { NSAlert.info("先填一个别名再登录"); return }
        if !SSHConfig.shared.entries.contains(where: { $0.aliasList().contains(alias) }) {
            NSAlert.info("别名 \(alias) 还没保存到 ~/.ssh/config，先点“保存修改”。")
            return
        }
        let (cmd, auto) = SSHAskpass.launchCommand(alias: alias, password: passwordField.stringValue)
        let opened = openTerminal(command: cmd)
        if let err = opened.error, opened.name == "终端" {
            // 两个终端都没能执行脚本：明确告诉用户，通常是“自动化”权限没给
            let a = NSAlert()
            a.messageText = "没能打开终端执行 ssh \(alias)"
            a.informativeText = "原因：\(err)\n\n常见原因是 macOS 的“自动化”授权被拒绝：打开 系统设置 → 隐私与安全性 → 自动化，勾选“IP切换器”下面的 iTerm（或终端）后重试；也可以临时在 终端 里执行 ssh 别名。"
            a.addButton(withTitle: "打开系统设置")
            a.addButton(withTitle: "知道了")
            if a.runModal() == .alertFirstButtonReturn {
                if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                    NSWorkspace.shared.open(u)
                }
            }
            setStatus("打开终端失败：\(err)")
            return
        }
        setStatus(auto
            ? "已在 \(opened.name) 打开 ssh \(alias)，密码由本机保存的记录自动填入（不写进 ssh 配置）。"
            : "已在 \(opened.name) 打开 ssh \(alias)，密码手动输入。")
    }

    @objc func importConfigDPressed() {
        let fm = FileManager.default
        let dir = (NSHomeDirectory() as NSString).appendingPathComponent(".ssh/config.d")
        guard fm.fileExists(atPath: dir) else {
            NSAlert.info("没有 ~/.ssh/config.d 目录。可以先建这个目录，并在 ~/.ssh/config 顶部写一行：\nInclude ~/.ssh/config.d/*", title: "没有可导入目录")
            return
        }
        let files = ((try? fm.contentsOfDirectory(atPath: dir)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
        if files.isEmpty {
            NSAlert.info("~/.ssh/config.d 里没有文件。")
            return
        }

        var known = Set(SSHConfig.shared.entries.flatMap { $0.aliasList() })
        var incoming: [SSHEntry] = []
        var skipped = 0
        for f in files {
            let p = (dir as NSString).appendingPathComponent(f)
            guard let text = try? String(contentsOfFile: p, encoding: .utf8) else { continue }
            for e in SSHConfig.parseEntries(text) {
                if e.aliasList().contains(where: { known.contains($0) }) {
                    skipped += 1
                    continue
                }
                known.formUnion(e.aliasList())
                incoming.append(e)
            }
        }

        if incoming.isEmpty {
            NSAlert.info("config.d 里 \(files.count) 个文件共 \(skipped) 条 Host，别名都已存在，无需导入。")
            return
        }

        let a = NSAlert()
        a.messageText = "从 config.d 导入 \(incoming.count) 条 Host？"
        a.informativeText = "扫描 \(files.count) 个文件，跳过 \(skipped) 条重名 Host。导入后会写入 ~/.ssh/config（原文件备份 config.bak）。"
        a.addButton(withTitle: "导入")
        a.addButton(withTitle: "取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }

        for e in incoming { SSHConfig.shared.append(e) }
        let r = SSHConfig.shared.save()
        editing = nil
        table.reloadData()
        setStatus(r.message + "\n导入来源：~/.ssh/config.d/" + files.joined(separator: ", "))
    }

    @objc func openFilePressed() {
        let p = SSHConfig.shared.filePath
        if !FileManager.default.fileExists(atPath: p) {
            NSAlert.info("还没有 ~/.ssh/config，先保存一条就会自动创建。")
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: p))
    }

    @objc func closePressed() {
        win.orderOut(nil)
    }
}

// ==================== 网络工具箱 ====================

enum SubnetCalc {

    static func parseIP(_ s: String) -> UInt32? {
        let parts = s.trimmingCharacters(in: .whitespaces).split(separator: ".")
        guard parts.count == 4 else { return nil }
        var v: UInt32 = 0
        for p in parts {
            guard let b = UInt32(p), b <= 255 else { return nil }
            v = (v << 8) | b
        }
        return v
    }

    static func ipStr(_ v: UInt32) -> String {
        return "\(v >> 24).\((v >> 16) & 0xFF).\((v >> 8) & 0xFF).\(v & 0xFF)"
    }

    static func maskFromBits(_ b: Int) -> UInt32 {
        if b <= 0 { return 0 }
        if b >= 32 { return 0xFFFFFFFF }
        return (0xFFFFFFFF << UInt32(32 - b)) & 0xFFFFFFFF
    }

    static func bitsFromMask(_ m: UInt32) -> Int? {
        var b = 0
        var x = m
        while x & 0x80000000 != 0 {
            b += 1
            x = (x << 1) & 0xFFFFFFFF
        }
        return x == 0 ? b : nil
    }

    /// 接受 24、/24、255.255.255.0、255.255.255.0/24
    static func parseMask(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        if let r = t.range(of: "/") {
            let tail = t[r.upperBound...].trimmingCharacters(in: .whitespaces)
            if let b = Int(tail), b >= 0, b <= 32 { return b }
        }
        let core = t.replacingOccurrences(of: "/", with: "")
        if let b = Int(core), b >= 0, b <= 32 { return b }
        if let m = parseIP(core) { return bitsFromMask(m) }
        return nil
    }
}

// ==================== 主机存活扫描 ====================

enum HostScan {

    /// 单接口的 IPv4 信息（只取有掩码的 inet，排除 loopback / link-local）
    static func ifaceInfo() -> [(dev: String, ip: UInt32, bits: Int)] {
        let out = NetTool.run("/sbin/ifconfig", []).output
        var result: [(dev: String, ip: UInt32, bits: Int)] = []
        var cur: String? = nil
        for raw in out.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if let first = line.first, first != " " && first != "\t" {
                if let colon = line.firstIndex(of: ":") {
                    cur = String(line[..<colon])
                }
                continue
            }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("inet "), !t.hasPrefix("inet6 ") {
                let comps = t.split(separator: " ")
                guard comps.count >= 4, let ip = SubnetCalc.parseIP(String(comps[1])) else { continue }
                var hex: String? = nil
                for (i, c) in comps.enumerated() where c == "netmask" && i + 1 < comps.count {
                    hex = String(comps[i + 1])
                }
                guard let h = hex else { continue }
                let hx = h.replacingOccurrences(of: "0x", with: "")
                guard let v = UInt32(hx, radix: 16), let bits = SubnetCalc.bitsFromMask(v) else { continue }
                if let dev = cur {
                    result.append((dev, ip, bits))
                }
            }
        }
        return result
    }

    /// 当前网段：优先默认路由接口，否则取第一个非 loopback / link-local 的接口
    static func currentSubnet() -> (net: UInt32, bits: Int, dev: String)? {
        let all = ifaceInfo()
        if let d = NetTool.defaultDevice() {
            for a in all where a.dev == d {
                return (a.ip & SubnetCalc.maskFromBits(a.bits), a.bits, a.dev)
            }
        }
        for a in all {
            let first = a.ip >> 24
            if first == 127 { continue }
            if (a.ip & 0xFFFF0000) == 0xA9FE0000 { continue } // 169.254.*
            return (a.ip & SubnetCalc.maskFromBits(a.bits), a.bits, a.dev)
        }
        return nil
    }

    static func rangeToIps(_ a: UInt32, _ b: UInt32, limit: Int = 4096) -> [String] {
        var r: [String] = []
        var v = a
        while v <= b {
            r.append(SubnetCalc.ipStr(v))
            if v == 0xFFFFFFFF { break }
            if r.count >= limit { break }
            v += 1
        }
        return r
    }

    /// 解析目标：空=当前网段，a.b.c.d/n=网段，a-b=范围，逗号=多 IP，其余=单 IP
    static func expandTarget(_ raw: String) -> (ips: [String], note: String)? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty {
            guard let cur = currentSubnet() else { return nil }
            let mask = SubnetCalc.maskFromBits(cur.bits)
            let bcast = cur.net | (~mask & 0xFFFFFFFF)
            let start = cur.net + 1
            let end = bcast > 0 ? bcast - 1 : bcast
            let note = "当前网段 \(SubnetCalc.ipStr(cur.net))/\(cur.bits)（\(cur.dev)）"
            return (rangeToIps(start, end), note)
        }
        if s.contains("/") {
            let parts = s.split(separator: "/")
            guard parts.count == 2,
                  let ip = SubnetCalc.parseIP(String(parts[0])),
                  let bits = SubnetCalc.parseMask(String(parts[1])) else { return nil }
            let mask = SubnetCalc.maskFromBits(bits)
            let net = ip & mask
            let bcast = net | (~mask & 0xFFFFFFFF)
            let start = net + 1
            let end = bcast > 0 ? bcast - 1 : bcast
            return (rangeToIps(start, end), "网段 \(SubnetCalc.ipStr(net))/\(bits)")
        }
        if s.contains("-") {
            let parts = s.split(separator: "-")
            guard parts.count == 2,
                  let a = SubnetCalc.parseIP(String(parts[0])),
                  let b = SubnetCalc.parseIP(String(parts[1])), a <= b else { return nil }
            return (rangeToIps(a, b), "范围 \(SubnetCalc.ipStr(a)) - \(SubnetCalc.ipStr(b))")
        }
        if s.contains(",") {
            let parts = s.split(separator: ",")
            var ips: [String] = []
            for p in parts {
                if let v = SubnetCalc.parseIP(String(p).trimmingCharacters(in: .whitespaces)) {
                    ips.append(SubnetCalc.ipStr(v))
                }
            }
            return ips.isEmpty ? nil : (ips, "\(ips.count) 个指定 IP")
        }
        if let v = SubnetCalc.parseIP(s) {
            return ([SubnetCalc.ipStr(v)], "指定 IP")
        }
        return nil
    }

    /// 单个地址探测：存活返回时延（ms），不通返回 nil
    static func pingProbe(_ ip: String, timeoutMs: Int32) -> Double? {
        let r = NetTool.run("/sbin/ping", ["-n", "-c", "1", "-W", "\(timeoutMs)", ip],
                            timeout: Double(timeoutMs) / 1000.0 + 3)
        guard r.code == 0 else { return nil }
        if let tr = r.output.range(of: "time=") {
            var rest = r.output[tr.upperBound...]
            if rest.hasPrefix("<") { rest = rest.dropFirst() }
            let num = rest.prefix { $0.isNumber || $0 == "." }
            if let v = Double(num) { return v }
        }
        return 0
    }

    /// 并发 ping 扫描，返回存活主机（IP + 时延，乱序，调用方自行排序）
    /// onProgress 在后台线程按进度回调（done 为已完成数量）
    static func scanAlive(_ ips: [String], timeoutMs: Int32,
                          onProgress: ((_ done: Int, _ total: Int) -> Void)? = nil) -> [(ip: String, ms: Double)] {
        var alive: [(ip: String, ms: Double)] = []
        let lock = NSLock()
        let total = ips.count
        var done = 0
        let step = max(1, total / 100)   // 最多约 100 次进度刷新
        var idx = 0
        let batch = 40
        while idx < total {
            let end = min(idx + batch, total)
            let slice = Array(ips[idx..<end])
            DispatchQueue.concurrentPerform(iterations: slice.count) { i in
                let ms = pingProbe(slice[i], timeoutMs: timeoutMs)
                lock.lock()
                done += 1
                if let m = ms { alive.append((slice[i], m)) }
                let d = done
                lock.unlock()
                if let cb = onProgress, d % step == 0 || d == total {
                    DispatchQueue.main.async { cb(d, total) }
                }
            }
            idx = end
        }
        return alive
    }

    // ---- MAC 厂商（OUI）判断 ----

    private static var ouiMap: [String: String]? = nil
    private static let ouiLock = NSLock()

    /// 读取随包的 OUI 表（Resources/oui.csv，每行：6 位十六进制前缀<TAB>厂商名）
    private static func ouiTable() -> [String: String] {
        ouiLock.lock(); defer { ouiLock.unlock() }
        if let m = ouiMap { return m }
        var m: [String: String] = [:]
        if let u = Bundle.main.url(forResource: "oui", withExtension: "csv"),
           let text = try? String(contentsOf: u, encoding: .utf8) {
            for raw in text.split(separator: "\n") {
                let line = String(raw)
                guard let tab = line.firstIndex(of: "\t") else { continue }
                let k = String(line[..<tab]).trimmingCharacters(in: .whitespaces).uppercased()
                let v = String(line[line.index(after: tab)...]).trimmingCharacters(in: .whitespaces)
                if k.count == 6 && !v.isEmpty { m[k] = v }
            }
        }
        ouiMap = m
        return m
    }

    /// 补齐被缩写的 MAC（macOS 的 arp 会省掉前导 0，如 4:a1:51:2c:e5:9c → 04:a1:51:2c:e5:9c），
    /// 也兼容 001c.4212.3456 这种点分写法；统一输出 6 段大写冒号格式，无法识别返回空串
    static func normalizeMAC(_ mac: String) -> String {
        let s = mac.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        let parts = s.components(separatedBy: CharacterSet(charactersIn: ":-")).filter { !$0.isEmpty }
        var octets: [String] = []
        if parts.count == 3 && parts.allSatisfy({ $0.count == 4 }) {
            for p in parts {
                let c = Array(p.uppercased())
                octets.append(String(c[0..<2])); octets.append(String(c[2..<4]))
            }
        } else if parts.count == 6 {
            for p in parts {
                let t = p.uppercased()
                octets.append(t.count == 1 ? "0" + t : t)
            }
        } else {
            let h = Array(s.uppercased())
            if h.count == 12 {
                for i in stride(from: 0, to: 12, by: 2) { octets.append(String(h[i..<(i + 2)])) }
            }
        }
        guard octets.count == 6,
              octets.allSatisfy({ $0.count == 2 && $0.allSatisfy({ $0.isHexDigit }) }) else { return "" }
        return octets.joined(separator: ":")
    }

    /// 由 MAC 判断厂商：组播 / 本地管理（随机）地址给出说明，其余查 OUI 表；查不到返回空串
    static func vendor(forMAC mac: String) -> String {
        let norm = normalizeMAC(mac)
        guard norm.count == 17 else { return "" }
        let hex = norm.replacingOccurrences(of: ":", with: "")
        guard let firstByte = UInt8(hex.prefix(2), radix: 16) else { return "" }
        if (firstByte & 0x01) != 0 { return "组播地址" }
        if (firstByte & 0x02) != 0 { return "本地随机 MAC" }
        return ouiTable()[String(hex.prefix(6))] ?? ""
    }

    /// 读 ARP 表：IP → MAC
    static func arpTable() -> [String: String] {
        // 必须用 -n（数字模式）：arp -a 会对表里查不到名字的条目做反查 DNS，在部分网络下会卡 90 秒以上甚至拿不到结果
        let direct = NetTool.run("/usr/sbin/arp", ["-an"], timeout: 8).output
        var map = parseArpText(direct)
        if map.isEmpty {
            // macOS 26 起 GUI 进程直接执行 arp -an 会拿到空表（系统把邻居表对非会话进程隐藏），
            // 改由 launchd 代跑同样的命令再读结果文件
            map = parseArpText(arpViaLaunchd())
        }
        return map
    }

    private static func parseArpText(_ out: String) -> [String: String] {
        var map: [String: String] = [:]
        for raw in out.split(separator: "\n") {
            let line = String(raw)
            guard let open = line.firstIndex(of: "("),
                  let close = line.firstIndex(of: ")"), close > open,
                  let at = line.range(of: " at ") else { continue }
            let ip = String(line[line.index(after: open)..<close])
            let rest = line[at.upperBound...]
            let rawMac = rest.split(separator: " ").first.map(String.init) ?? ""
            if rawMac.contains(":") {
                let nm = normalizeMAC(rawMac)
                map[ip] = nm.isEmpty ? rawMac : nm
            }
        }
        return map
    }

    /// 经 launchd 执行 `arp -an` 并返回输出（结果文件用 mv 原子落地，避免读到半截）
    private static func arpViaLaunchd() -> String {
        let pid = ProcessInfo.processInfo.processIdentifier
        let label = "com.lindong.ipswitcher.arp.\(pid).\(Int(Date().timeIntervalSince1970 * 1000))"
        let dir = NSTemporaryDirectory()
        let tmp = dir + "ipswitcher_arp_\(pid).txt"
        let part = tmp + ".part"
        try? FileManager.default.removeItem(atPath: tmp)
        try? FileManager.default.removeItem(atPath: part)
        let cmd = "/usr/sbin/arp -an > '\(part)' 2>&1; mv -f '\(part)' '\(tmp)'"
        NetTool.run("/bin/launchctl", ["submit", "-l", label, "--", "/bin/sh", "-c", cmd], timeout: 8)
        var out = ""
        for _ in 0..<40 {
            if let t = try? String(contentsOfFile: tmp, encoding: .utf8), !t.isEmpty {
                out = t
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        NetTool.run("/bin/launchctl", ["remove", label], timeout: 3)
        try? FileManager.default.removeItem(atPath: tmp)
        return out
    }
}

// 工具箱里的输入框：单击即全选，粘贴/输入直接覆盖示例值
struct TraceHopInfo {
    let n: Int
    let ip: String
    let avgMs: Double?
    let isTarget: Bool
    let mode: String
}

struct TraceRow {
    var n: Int
    var ip: String
    var avg: Double?
    var isTarget: Bool
    var geo: String?
    var proto: String
}

func tracePad(_ s: String, _ width: Int) -> String {
    var w = 0
    for u in s.unicodeScalars {
        let wide = (u.value >= 0x1100 && u.value <= 0x115F)
            || (u.value >= 0x2E80 && u.value <= 0xA4CF)
            || (u.value >= 0xAC00 && u.value <= 0xD7A3)
            || (u.value >= 0xF900 && u.value <= 0xFAFF)
            || (u.value >= 0xFE30 && u.value <= 0xFE6F)
            || (u.value >= 0xFF00 && u.value <= 0xFF60)
            || (u.value >= 0xFFE0 && u.value <= 0xFFE6)
        w += wide ? 2 : 1
    }
    if w >= width { return s }
    return s + String(repeating: " ", count: width - w)
}

final class ToolField: NSTextField {
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            DispatchQueue.main.async { [weak self] in self?.currentEditor()?.selectAll(nil) }
        }
        return ok
    }
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount <= 1, let ed = currentEditor() { ed.selectAll(nil) }
    }
}

final class ToolsWindow: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {

    struct ConnRow {
        let proto: String
        let process: String
        let local: String
        let remote: String
        let state: String
        var geo: String = ""
        var isp: String = ""
    }

    let win: NSWindow
    var tabs: NSTabView!

    var tcpHost: NSTextField!
    var tcpPort: NSTextField!
    var tcpCount: NSTextField!
    var tcpTimeout: NSTextField!
    var tcpOut: NSTextView!
    var tcpBtn: NSButton!
    var tcpBusy = false

    var udpHost: NSTextField!
    var udpPort: NSTextField!
    var udpTimeout: NSTextField!
    var udpPayload: NSTextField!
    var udpOut: NSTextView!
    var udpBtn: NSButton!

    var snIP: NSTextField!
    var snMask: NSComboBox!
    var snCount: NSPopUpButton!
    var snOut: NSTextView!

    var sumIn: NSTextView!
    var sumOut: NSTextView!

    var sessProto: NSSegmentedControl!
    var sessFilter: NSSearchField!
    var sessTable: NSTableView!
    var sessLabel: NSTextField!
    var sessAll: [ConnRow] = []
    var sessShown: [ConnRow] = []
    var sessTimer: Timer?
    var autoCheck: NSButton!

    var icmpHost: NSTextField!
    var icmpCount: NSTextField!
    var icmpTimeout: NSTextField!
    var icmpOut: NSTextView!
    var icmpBtn: NSButton!
    var icmpBusy = false

    var scanHost: NSTextField!
    var scanPorts: NSTextField!
    var scanTimeout: NSTextField!
    var scanOut: NSTextView!
    var scanBtn: NSButton!
    var scanBusy = false

    var whoisTarget: NSTextField!
    var whoisOut: NSTextView!
    var whoisBtn: NSButton!
    var whoisBusy = false

    var dnsName: NSTextField!
    var dnsType: NSPopUpButton!
    var dnsServer: NSTextField!
    var dnsOut: NSTextView!
    var dnsBtn: NSButton!
    var dnsBusy = false

    var traceHost: NSTextField!
    var traceMax: NSTextField!
    var traceWait: NSTextField!
    var traceOut: NSTextView!
    var traceBtn: NSButton!
    var traceBusy = false
    var traceHeader = ""
    var traceRows: [TraceRow] = []
    var traceTail = ""
    var traceGeoPending: [String] = []
    var traceNote = ""
    var traceSubPending = 0
    var traceProcs: [Process] = []
    var traceFinished = false
    var traceStopHop: Int? = nil

    var hostTarget: NSTextField!
    var hostTimeout: NSTextField!
    var hostOut: NSTextView!
    var hostBtn: NSButton!
    var hostBar: NSProgressIndicator!
    var hostStatus: NSTextField!
    var hostExportBtn: NSButton!
    var hostBusy = false
    var hostHits: [(ip: String, ms: Double, mac: String, vendor: String)] = []
    var hostScanNote = ""

    // 回车即执行：输入框 → 动作
    var enterMap: [ObjectIdentifier: Selector] = [:]
    var enterFields: [NSTextField] = []

    override init() {
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 620),
                       styleMask: [.titled, .closable, .resizable],
                       backing: .buffered, defer: false)
        win.title = "网络工具箱"
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 760, height: 520)
        super.init()

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        win.contentView = content

        tabs = NSTabView(frame: NSRect(x: 12, y: 12, width: 876, height: 596))
        content.addSubview(tabs)

        addTab("TCP 探测", buildTCPPage())
        addTab("UDP 探测", buildUDPPage())
        addTab("子网换算", buildSubnetPage())
        addTab("路由汇总", buildSummaryPage())
        addTab("TCP / UDP 会话", buildSessionPage())
        addTab("ICMP", buildICMPPage())
        addTab("端口扫描", buildScanPage())
        addTab("主机扫描", buildHostScanPage())
        addTab("WHOIS", buildWhoisPage())
        addTab("DNS", buildDNSPage())
        addTab("Traceroute", buildTracePage())

        wireEnterKeys()
        win.center()
    }

    func addTab(_ title: String, _ view: NSView) {
        let item = NSTabViewItem(identifier: title)
        item.label = title
        item.view = view
        tabs.addTabViewItem(item)
    }

    // ---------- 通用控件 ----------

    func lbl(_ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> NSTextField {
        let l = NSTextField(labelWithString: t)
        l.font = NSFont.systemFont(ofSize: 12)
        l.frame = NSRect(x: x, y: y, width: w, height: 18)
        return l
    }

    func txt(_ value: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> NSTextField {
        let f = ToolField(string: value)
        f.font = NSFont.systemFont(ofSize: 12)
        f.frame = NSRect(x: x, y: y, width: w, height: 24)
        return f
    }

    // 读取输入框内容：粘贴进来的换行、制表符统一清成空格并去掉首尾空白
    func fieldText(_ f: NSTextField) -> String {
        let s = f.stringValue
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // 给每个输入框绑定「回车 = 开始对应操作」
    func wireEnterKeys() {
        let map: [(NSTextField, Selector)] = [
            (tcpHost, #selector(runTCP)), (tcpPort, #selector(runTCP)),
            (tcpCount, #selector(runTCP)), (tcpTimeout, #selector(runTCP)),
            (udpHost, #selector(runUDP)), (udpPort, #selector(runUDP)),
            (udpTimeout, #selector(runUDP)), (udpPayload, #selector(runUDP)),
            (snIP, #selector(runSubnet)),
            (icmpHost, #selector(runICMP)), (icmpCount, #selector(runICMP)),
            (icmpTimeout, #selector(runICMP)),
            (scanHost, #selector(runScan)), (scanPorts, #selector(runScan)),
            (scanTimeout, #selector(runScan)),
            (hostTarget, #selector(runHostScan)), (hostTimeout, #selector(runHostScan)),
            (whoisTarget, #selector(runWhois)),
            (dnsName, #selector(runDNS)), (dnsServer, #selector(runDNS)),
            (traceHost, #selector(runTrace)), (traceMax, #selector(runTrace)),
            (traceWait, #selector(runTrace)),
            (sessFilter, #selector(filterChanged))
        ]
        for (f, sel) in map {
            enterMap[ObjectIdentifier(f)] = sel
            enterFields.append(f)
            f.delegate = self
        }
        snMask.target = self
        snMask.action = #selector(runSubnet)
    }

    // 进入输入框时全选已有内容，直接粘贴即可覆盖示例值
    func controlTextDidBeginEditing(_ obj: Notification) {
        guard let f = obj.object as? NSTextField, enterMap[ObjectIdentifier(f)] != nil else { return }
        if let tv = obj.userInfo?["NSFieldEditor"] as? NSTextView {
            tv.selectAll(nil)
        }
    }

    // 回车（含小键盘 Enter）直接执行对应操作
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        let isNewline = commandSelector == #selector(NSResponder.insertNewline(_:))
            || commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))
        guard isNewline, let f = control as? NSTextField, let sel = enterMap[ObjectIdentifier(f)] else { return false }
        // 统一清掉各框里粘贴带入的换行/制表符，避免肉眼看不到的脏字符
        for t in enterFields { t.stringValue = fieldText(t) }
        NSApp.sendAction(sel, to: self, from: f)
        return true
    }

    func outBox(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, editable: Bool = true) -> (NSScrollView, NSTextView) {
        let scroll = NSScrollView(frame: NSRect(x: x, y: y, width: w, height: h))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        tv.isEditable = editable
        tv.isRichText = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.textContainerInset = NSSize(width: 5, height: 7)
        tv.autoresizingMask = [.width, .height]
        scroll.documentView = tv
        return (scroll, tv)
    }

    // ---------- TCP 探测 ----------

    func buildTCPPage() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 550))
        let H = v.frame.height
        v.addSubview(lbl("主机", 16, H - 34, 44))
        tcpHost = txt("www.baidu.com", 62, H - 38, 210)
        v.addSubview(tcpHost)
        v.addSubview(lbl("端口", 282, H - 34, 40))
        tcpPort = txt("443", 324, H - 38, 76)
        v.addSubview(tcpPort)
        v.addSubview(lbl("次数", 410, H - 34, 40))
        tcpCount = txt("4", 452, H - 38, 46)
        v.addSubview(tcpCount)
        v.addSubview(lbl("超时ms", 508, H - 34, 56))
        tcpTimeout = txt("3000", 566, H - 38, 62)
        v.addSubview(tcpTimeout)

        tcpBtn = NSButton(title: "开始 TCP 探测", target: self, action: #selector(runTCP))
        tcpBtn.frame = NSRect(x: 668, y: H - 40, width: 172, height: 28)
        tcpBtn.bezelStyle = .rounded
        v.addSubview(tcpBtn)

        let (s, t) = outBox(16, 16, 828, H - 68)
        tcpOut = t
        tcpOut.string = """
        TCP 探测：对目标端口发起 TCP 三次握手（connect），
        只用端口通不通 + 握手耗时判断，不受 ICMP 被禁影响。

        典型用法：测某台服务器的 443 / 22 / 3389 是否可达，
        以及跨境线路的握手延迟。

        填好主机与端口后点「开始 TCP 探测」。
        """
        v.addSubview(s)
        return v
    }

    @objc func runTCP() {
        guard !tcpBusy else { return }
        let host = fieldText(tcpHost)
        guard !host.isEmpty else { NSSound.beep(); return }
        guard let port = Int32(fieldText(tcpPort)), port > 0, port < 65536 else {
            NSSound.beep()
            return
        }
        let count = max(1, min(20, Int(fieldText(tcpCount)) ?? 4))
        let tmoRaw = Int(fieldText(tcpTimeout)) ?? 3000
        let tmo = Int32(max(200, min(30000, tmoRaw)))
        tcpBusy = true
        tcpBtn.isEnabled = false
        tcpOut.string = "正在测试 \(host):\(port) …\n"
        DispatchQueue.global().async {
            var lines: [String] = []
            var okList: [Double] = []
            for i in 1...count {
                let r = NetTool.tcpProbe(host: host, port: port, timeoutMs: tmo)
                if r.ok {
                    okList.append(r.ms)
                    lines.append(String(format: "第 %d 次   ✅ %6.1f ms", i, r.ms))
                } else {
                    lines.append("第 \(i) 次   ❌ \(r.msg)")
                }
                let snapshot = lines
                DispatchQueue.main.async { self.tcpOut.string = snapshot.joined(separator: "\n") }
                if i < count { Thread.sleep(forTimeInterval: 0.25) }
            }
            var tail: [String] = ["", "目标：\(host):\(port)"]
            if okList.isEmpty {
                tail.append("结果：\(count) 次全部失败。端口可能关闭，或被中间设备丢弃。")
            } else {
                let mn = okList.min()!
                let mx = okList.max()!
                let avg = okList.reduce(0, +) / Double(okList.count)
                tail.append(String(format: "成功 %d/%d   最小 %.1f ms   平均 %.1f ms   最大 %.1f ms",
                                   okList.count, count, mn, avg, mx))
            }
            let snapshot = lines
            let tails = tail
            DispatchQueue.main.async {
                self.tcpOut.string = snapshot.joined(separator: "\n") + "\n" + tails.joined(separator: "\n")
                self.tcpBusy = false
                self.tcpBtn.isEnabled = true
            }
        }
    }

    // ---------- UDP 探测 ----------

    func buildUDPPage() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 550))
        let H = v.frame.height
        v.addSubview(lbl("主机", 16, H - 34, 44))
        udpHost = txt("8.8.8.8", 62, H - 38, 210)
        v.addSubview(udpHost)
        v.addSubview(lbl("端口", 282, H - 34, 40))
        udpPort = txt("53", 324, H - 38, 76)
        v.addSubview(udpPort)
        v.addSubview(lbl("超时ms", 410, H - 34, 56))
        udpTimeout = txt("2000", 468, H - 38, 64)
        v.addSubview(udpTimeout)
        v.addSubview(lbl("载荷", 542, H - 34, 40))
        udpPayload = txt("", 584, H - 38, 256)
        v.addSubview(udpPayload)

        udpBtn = NSButton(title: "发送 UDP 探测", target: self, action: #selector(runUDP))
        udpBtn.frame = NSRect(x: 668, y: H - 84, width: 172, height: 28)
        udpBtn.bezelStyle = .rounded
        v.addSubview(udpBtn)

        let (s, t) = outBox(16, 16, 828, H - 100)
        udpOut = t
        udpOut.string = """
        UDP 探测：向目标端口发一个 UDP 包，看是否收到回包或 ICMP 端口不可达。

        注意：UDP 无连接，没有回包不等于不可达——服务可能只收不回，
        或中间设备静默丢弃。要判断「端口是否开放」，更可靠的是用业务
        协议的合法请求（如 DNS 查询）作为载荷。

        示例：8.8.8.8:53，载荷留空会发送一个最小 DNS 查询。
        """
        v.addSubview(s)
        return v
    }

    @objc func runUDP() {
        let host = fieldText(udpHost)
        guard !host.isEmpty else { NSSound.beep(); return }
        guard let port = Int32(fieldText(udpPort)), port > 0, port < 65536 else {
            NSSound.beep()
            return
        }
        let tmo = max(200, min(30000, Int32(fieldText(udpTimeout)) ?? 2000))
        let payload = fieldText(udpPayload)
        udpBtn.isEnabled = false
        udpOut.string = "正在向 \(host):\(port) 发送 UDP 探测…\n"
        DispatchQueue.global().async {
            let out = NetTool.udpProbe(host: host, port: port, timeoutMs: tmo, payload: payload)
            DispatchQueue.main.async {
                self.udpOut.string = out
                self.udpBtn.isEnabled = true
            }
        }
    }

    // ---------- 子网换算 ----------

    func buildSubnetPage() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 550))
        let H = v.frame.height
        v.addSubview(lbl("网络地址块", 16, H - 34, 76))
        snIP = txt("192.168.168.102", 96, H - 38, 190)
        v.addSubview(snIP)
        v.addSubview(lbl("子网掩码", 294, H - 34, 62))
        snMask = NSComboBox(frame: NSRect(x: 358, y: H - 38, width: 182, height: 26))
        snMask.font = NSFont.systemFont(ofSize: 11)
        snMask.usesDataSource = false
        snMask.numberOfVisibleItems = 12
        for b in 0...32 {
            snMask.addItem(withObjectValue: "\(SubnetCalc.ipStr(SubnetCalc.maskFromBits(b)))/\(b)")
        }
        snMask.stringValue = "255.255.255.0/24"
        v.addSubview(snMask)
        v.addSubview(lbl("子网数", 548, H - 34, 52))
        snCount = NSPopUpButton(frame: NSRect(x: 600, y: H - 40, width: 78, height: 26), pullsDown: false)
        snCount.font = NSFont.systemFont(ofSize: 11)
        for c in [1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024] {
            snCount.addItem(withTitle: "\(c)")
        }
        snCount.selectItem(withTitle: "1")
        v.addSubview(snCount)
        let b = NSButton(title: "换算", target: self, action: #selector(runSubnet))
        b.frame = NSRect(x: 688, y: H - 40, width: 72, height: 28)
        b.bezelStyle = .rounded
        v.addSubview(b)
        let cb = NSButton(title: "复制结果", target: self, action: #selector(copySubnet(_:)))
        cb.frame = NSRect(x: 768, y: H - 40, width: 76, height: 28)
        cb.bezelStyle = .rounded
        v.addSubview(cb)

        let (s, t) = outBox(16, 16, 828, H - 68)
        snOut = t
        snOut.string = "填网络地址块（可带 /24）、选子网掩码与子网数，点「换算」。"
        v.addSubview(s)
        return v
    }

    @objc func runSubnet() {
        let rawIP = fieldText(snIP)
        var ipText = rawIP
        var inlineBits: Int? = nil
        if let r = rawIP.range(of: "/") {
            let tail = String(rawIP[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            if let b = Int(tail), b >= 0, b <= 32 {
                inlineBits = b
                ipText = String(rawIP[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
        }
        guard let ip = SubnetCalc.parseIP(ipText) else {
            NSSound.beep()
            snOut.string = "网络地址块格式不正确，应形如 192.168.168.0 或 192.168.168.0/24。"
            return
        }
        let maskRaw = snMask.stringValue.trimmingCharacters(in: .whitespaces)
        var bitsOpt: Int? = nil
        if let inline = inlineBits {
            // 网络地址块自带 /前缀 时以其为准，并同步下拉显示
            bitsOpt = inline
            snMask.stringValue = "\(SubnetCalc.ipStr(SubnetCalc.maskFromBits(inline)))/\(inline)"
        } else if !maskRaw.isEmpty {
            bitsOpt = SubnetCalc.parseMask(maskRaw)
        }
        guard let baseBits = bitsOpt else {
            NSSound.beep()
            snOut.string = "子网掩码无法识别：请从下拉选择（形如 255.255.255.0/24），或手填 24、/24、255.255.255.0。"
            return
        }

        let wantCount = max(1, min(1024, Int(snCount.titleOfSelectedItem ?? "1") ?? 1))
        var needBits = 0
        while (1 << needBits) < wantCount { needBits += 1 }
        let actualCount = 1 << needBits
        let newBits = baseBits + needBits
        if newBits > 32 {
            snOut.string = "子网数超出范围：/\(baseBits) 最多拆成 \(1 << (32 - baseBits)) 个子网。"
            return
        }

        let baseMask = SubnetCalc.maskFromBits(baseBits)
        let baseNet = ip & baseMask
        let baseBcast = baseNet | (~baseMask & 0xFFFFFFFF)
        let wildcard = ~baseMask & 0xFFFFFFFF
        let total = UInt64(baseBcast - baseNet) + 1
        let usable = baseBits >= 31 ? (baseBits == 32 ? 0 : 2) : (baseBcast - baseNet - 1)

        func ipClass(_ v: UInt32) -> String {
            let first = Int((v >> 24) & 0xFF)
            switch first {
            case 0: return "—（保留）"
            case 1...126: return "A"
            case 128...191: return "B"
            case 192...223: return "C"
            case 224...239: return "D（组播）"
            default: return "E"
            }
        }
        func ipType(_ v: UInt32) -> String {
            if (v & 0xFF000000) == 0x7F000000 { return "环回（本机）" }
            if (v & 0xFFFF0000) == 0xA9FE0000 { return "链路本地（169.254/16）" }
            if (v & 0xFF000000) == 0x0A000000 { return "私有（10/8）" }
            if (v & 0xFFF00000) == 0xAC100000 { return "私有（172.16/12）" }
            if (v & 0xFFF00000) == 0xC0A00000 { return "私有（192.168/16）" }
            if (v & 0xF0000000) == 0xE0000000 { return "组播" }
            if (v & 0xFF000000) == 0x00000000 { return "保留（0/8）" }
            return "公网"
        }
        func bin(_ v: UInt32) -> String {
            var s = ""
            for i in (0..<32).reversed() {
                let bit = (v >> UInt32(i)) & 1
                s += bit == 1 ? "1" : "0"
                if i % 8 == 0 && i != 0 { s += "." }
            }
            return s
        }
        func pad(_ str: String, _ w: Int) -> String {
            let n = str.count
            return n >= w ? str + "  " : str + String(repeating: " ", count: w - n)
        }

        var lines: [String] = []
        lines.append("网络地址块    \(ipText)\(inlineBits.map { "/\($0)" } ?? "")")
        lines.append("基础网络      \(SubnetCalc.ipStr(baseNet))/\(baseBits)")
        let subMask = SubnetCalc.maskFromBits(newBits)
        let subWild = ~subMask & 0xFFFFFFFF
        let subSize: UInt64 = UInt64(1) << UInt64(32 - newBits)
        let subUsable: UInt64 = newBits >= 31 ? (newBits == 32 ? 1 : 2) : (subSize - 2)
        let firstEnd = baseNet + UInt32(subSize - 1)
        if actualCount > 1 {
            lines.append("              （以下为拆成 \(actualCount) 个 /\(newBits) 子网后，每个子网的取值）")
            lines.append("子网掩码      \(SubnetCalc.ipStr(subMask))（/\(newBits)）")
            lines.append("外壳掩码      \(SubnetCalc.ipStr(subWild))")
            if newBits >= 31 {
                lines.append("主机地址范围  \(SubnetCalc.ipStr(baseNet)) ~ \(SubnetCalc.ipStr(firstEnd))（第 1 个子网）")
            } else {
                lines.append("主机地址范围  \(SubnetCalc.ipStr(baseNet + 1)) ~ \(SubnetCalc.ipStr(firstEnd - 1))（第 1 个子网）")
            }
            lines.append("广播地址      \(SubnetCalc.ipStr(firstEnd))（第 1 个子网）")
            lines.append("可用主机数    \(subUsable)（每子网；\(actualCount) 个子网合计 \(subUsable * UInt64(actualCount))）")
        } else {
            lines.append("子网掩码      \(SubnetCalc.ipStr(baseMask))")
            lines.append("外壳掩码      \(SubnetCalc.ipStr(wildcard))")
            if baseBits >= 31 {
                lines.append("主机地址范围  —（点对点 / 单机地址）")
            } else {
                lines.append("主机地址范围  \(SubnetCalc.ipStr(baseNet + 1)) ~ \(SubnetCalc.ipStr(baseBcast - 1))")
            }
            lines.append("广播地址      \(SubnetCalc.ipStr(baseBcast))")
            lines.append("可用主机数    \(usable)（总地址 \(total)）")
        }
        lines.append("IP 类别       \(ipClass(ip))")
        lines.append("IP 类型       \(ipType(ip))")
        lines.append("整数 ID       \(ip)（0x\(String(format: "%08X", ip))）")
        lines.append("短地址        \(SubnetCalc.ipStr(baseNet).replacingOccurrences(of: ".0", with: ""))/\(newBits)")
        lines.append("")

        let size = UInt64(1) << UInt64(32 - newBits)
        let perUsable: UInt64 = newBits >= 31 ? (newBits == 32 ? 1 : 2) : (size - 2)
        lines.append("子网划分      \(actualCount) 个子网，每个 /\(newBits)（每子网可用 \(perUsable) 台）")
        if actualCount != wantCount {
            lines.append("              注意：子网数须为 2 的幂，已按 \(actualCount) 个计算。")
        }
        lines.append("")
        lines.append("子网明细")
        lines.append("ID   子网地址             主机地址范围                        广播地址")
        let showCount = min(actualCount, 64)
        for i in 0..<showCount {
            let start = baseNet + UInt32(UInt64(i) * size)
            let end = start + UInt32(size - 1)
            let addr = "\(SubnetCalc.ipStr(start))/\(newBits)"
            if newBits >= 31 {
                lines.append(pad("\(i + 1)", 5) + pad(addr, 21)
                    + pad("\(SubnetCalc.ipStr(start)) ~ \(SubnetCalc.ipStr(end))", 36)
                    + SubnetCalc.ipStr(end))
            } else {
                lines.append(pad("\(i + 1)", 5) + pad(addr, 21)
                    + pad("\(SubnetCalc.ipStr(start + 1)) ~ \(SubnetCalc.ipStr(end - 1))", 36)
                    + SubnetCalc.ipStr(end))
            }
        }
        if actualCount > showCount {
            lines.append("… 共 \(actualCount) 个子网，此处仅显示前 \(showCount) 个")
        }
        lines.append("")
        lines.append("二进制（基础网络）")
        lines.append("  IP         \(bin(ip))")
        lines.append("  掩码       \(bin(baseMask))")
        if newBits != baseBits { lines.append("  子网掩码   \(bin(subMask))") }
        lines.append("  网络       \(bin(baseNet))")
        lines.append("  广播       \(bin(baseBcast))")
        snOut.string = lines.joined(separator: "\n")
    }

    // ---------- 路由汇总 ----------

    func buildSummaryPage() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 550))
        let H = v.frame.height
        v.addSubview(lbl("输入网段（每行一个，支持 10.0.0.0/24 或 10.0.0.0 255.255.255.0）", 16, H - 30, 470))

        let b = NSButton(title: "计算汇总", target: self, action: #selector(runSummary))
        b.frame = NSRect(x: 600, y: H - 36, width: 120, height: 28)
        b.bezelStyle = .rounded
        v.addSubview(b)
        let cb = NSButton(title: "复制结果", target: self, action: #selector(copySummary(_:)))
        cb.frame = NSRect(x: 742, y: H - 36, width: 102, height: 28)
        cb.bezelStyle = .rounded
        v.addSubview(cb)

        let (s1, t1) = outBox(16, H - 160, 828, 120)
        sumIn = t1
        sumIn.string = "10.0.0.0/24\n10.0.1.0/24\n10.0.2.0/24\n10.0.3.0/24"
        v.addSubview(s1)

        v.addSubview(lbl("计算结果", 16, H - 186, 100))
        let (s2, t2) = outBox(16, 16, 828, H - 210)
        sumOut = t2
        sumOut.string = "点「计算汇总」，得到覆盖这些网段的最小 CIDR。"
        v.addSubview(s2)
        return v
    }

    struct NetRange {
        let net: UInt32
        let bcast: UInt32
        let bits: Int
        let text: String
    }

    func parseCIDRLine(_ raw: String) -> NetRange? {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty { return nil }
        let parts = line.split(whereSeparator: { $0 == "/" || $0 == " " || $0 == "\t" })
        guard parts.count >= 2 else { return nil }
        guard let ip = SubnetCalc.parseIP(String(parts[0])) else { return nil }
        guard let bits = SubnetCalc.parseMask(String(parts[1])) else { return nil }
        let mask = SubnetCalc.maskFromBits(bits)
        let net = ip & mask
        let bcast = net | (~mask & 0xFFFFFFFF)
        return NetRange(net: net, bcast: bcast, bits: bits, text: "\(SubnetCalc.ipStr(net))/\(bits)")
    }

    @objc func runSummary() {
        let raw = sumIn.string
        var ranges: [NetRange] = []
        var bad: [String] = []
        for line in raw.split(separator: "\n") {
            let s = String(line).trimmingCharacters(in: .whitespaces)
            if s.isEmpty || s.hasPrefix("#") { continue }
            if let r = parseCIDRLine(s) { ranges.append(r) } else { bad.append(s) }
        }
        if ranges.isEmpty {
            sumOut.string = "没有解析到有效网段。示例：10.0.0.0/24 或 10.0.0.0 255.255.255.0"
            return
        }

        let orig: [(UInt32, UInt32)] = ranges.map { ($0.net, $0.bcast) }.sorted { $0.0 < $1.0 }

        // 1) 始终按「整体跨度」做最少条数汇总：从最小网段起点到最大网段终点，
        //    用二进制分解成条数最少的 CIDR（允许覆盖中间未列出的地址，后面逐段标出）。
        let spanLo = orig.first!.0
        let spanHi = orig.map { $0.1 }.max()!
        var blocks: [(net: UInt32, bits: Int)] = []
        var cur = spanLo
        while true {
            var size = cur == 0 ? 32 : min(32, Int(cur.trailingZeroBitCount))
            while size > 0 {
                let span = (UInt64(1) << UInt64(size)) - 1
                if UInt64(cur) + span <= UInt64(spanHi) { break }
                size -= 1
            }
            let m = SubnetCalc.maskFromBits(32 - size)
            let net = cur & m
            blocks.append((net, 32 - size))
            let endAddr = net | (~m & 0xFFFFFFFF)
            if endAddr >= spanHi { break }
            cur = endAddr + 1
        }

        // 3) 额外覆盖 = 汇总块 减去 原始网段
        func subtract(_ lo: UInt32, _ hi: UInt32, cuts: [(UInt32, UInt32)]) -> [(UInt32, UInt32)] {
            var res: [(UInt32, UInt32)] = []
            var cur = lo
            var done = false
            for c in cuts {
                if done { break }
                if c.1 < cur { continue }
                if c.0 > hi { break }
                if c.0 > cur { res.append((cur, min(hi, c.0 - 1))) }
                if c.1 >= hi { done = true; break }
                cur = c.1 + 1
            }
            if !done && cur <= hi { res.append((cur, hi)) }
            return res
        }
        var extras: [(UInt32, UInt32)] = []
        for b in blocks {
            let m = SubnetCalc.maskFromBits(b.bits)
            let hi = b.net | (~m & 0xFFFFFFFF)
            extras.append(contentsOf: subtract(b.net, hi, cuts: orig))
        }
        let totalExtra = extras.reduce(UInt64(0)) { $0 + UInt64($1.1 - $1.0 + 1) }

        var lines: [String] = []
        lines.append("共 \(ranges.count) 个网段 → 汇总为 \(blocks.count) 条 CIDR（条数最少，额外覆盖已标注）")
        lines.append("")
        lines.append("汇总结果")
        for b in blocks {
            let m = SubnetCalc.maskFromBits(b.bits)
            let hi = b.net | (~m & 0xFFFFFFFF)
            lines.append("  \(SubnetCalc.ipStr(b.net))/\(b.bits)    范围 \(SubnetCalc.ipStr(b.net)) ~ \(SubnetCalc.ipStr(hi))")
        }
        lines.append("")
        lines.append("覆盖检查")
        if extras.isEmpty {
            lines.append("  ✅ 正好覆盖，无多余地址（可直接用这几条路由）")
        } else {
            lines.append("  ⚠️ 额外覆盖 \(totalExtra) 个地址（不在输入网段内，宣告后会被一并包含）：")
            for e in extras.prefix(20) {
                lines.append("    \(SubnetCalc.ipStr(e.0)) ~ \(SubnetCalc.ipStr(e.1))    （\(e.1 - e.0 + 1) 个地址）")
            }
            if extras.count > 20 { lines.append("    …共 \(extras.count) 段，仅显示前 20 段") }
            let spanTotal = UInt64(spanHi - spanLo) + 1
            if spanTotal > 0, Double(totalExtra) / Double(spanTotal) > 0.3 {
                lines.append("")
                lines.append("  提示：额外覆盖比例较高（\(Int(Double(totalExtra) / Double(spanTotal) * 100))%），")
                lines.append("        若两端网段相距很远，建议分开分两批汇总，避免宣告过大范围。")
            }
        }
        lines.append("")
        lines.append("明细")
        for r in ranges {
            let covered = blocks.contains { b -> Bool in
                let m = SubnetCalc.maskFromBits(b.bits)
                let hi = b.net | (~m & 0xFFFFFFFF)
                return r.net >= b.net && r.bcast <= hi
            }
            let pad = r.text.padding(toLength: 20, withPad: " ", startingAt: 0)
            lines.append("  \(pad)\(covered ? "✅ 已被汇总覆盖" : "⚠️ 未被覆盖（异常）")")
        }
        if !bad.isEmpty {
            lines.append("")
            lines.append("无法解析的行：\(bad.joined(separator: " | "))")
        }
        sumOut.string = lines.joined(separator: "\n")
    }

    @objc func copySubnet(_ sender: NSButton) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(snOut.string, forType: .string)
        flashTitle(sender, "已复制 ✓")
    }

    @objc func copySummary(_ sender: NSButton) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(sumOut.string, forType: .string)
        flashTitle(sender, "已复制 ✓")
    }

    func flashTitle(_ b: NSButton, _ text: String) {
        let old = b.title
        b.title = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { b.title = old }
    }

    // ---------- 会话列表 ----------

    func buildSessionPage() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 550))
        let H = v.frame.height

        sessProto = NSSegmentedControl(labels: ["TCP", "UDP"], trackingMode: .selectOne, target: self, action: #selector(protoChanged))
        sessProto.frame = NSRect(x: 16, y: H - 40, width: 140, height: 26)
        sessProto.selectedSegment = 0
        v.addSubview(sessProto)

        sessFilter = NSSearchField(frame: NSRect(x: 168, y: H - 40, width: 260, height: 26))
        sessFilter.placeholderString = "过滤：地址 / 端口 / 状态 / 归属地"
        sessFilter.target = self
        sessFilter.action = #selector(filterChanged)
        v.addSubview(sessFilter)

        let rb = NSButton(title: "刷新", target: self, action: #selector(refreshSessions))
        rb.frame = NSRect(x: 440, y: H - 40, width: 88, height: 26)
        rb.bezelStyle = .rounded
        v.addSubview(rb)

        autoCheck = NSButton(checkboxWithTitle: "自动刷新（5 秒）", target: self, action: #selector(toggleAuto))
        autoCheck.frame = NSRect(x: 540, y: H - 38, width: 160, height: 22)
        v.addSubview(autoCheck)

        sessLabel = lbl("", 710, H - 34, 140)
        sessLabel.alignment = .right
        v.addSubview(sessLabel)

        let scroll = NSScrollView(frame: NSRect(x: 16, y: 16, width: 828, height: H - 70))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder

        sessTable = NSTableView()
        sessTable.rowHeight = 22
        sessTable.usesAlternatingRowBackgroundColors = true
        sessTable.dataSource = self
        sessTable.delegate = self
        sessTable.allowsMultipleSelection = true
        let cols: [(String, String, CGFloat)] = [
            ("proto", "协议", 44),
            ("process", "进程", 108),
            ("local", "本地地址", 164),
            ("remote", "对端地址", 164),
            ("state", "状态", 76),
            ("geo", "归属地", 214)
        ]
        for (id, title, w) in cols {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = w
            sessTable.addTableColumn(c)
        }
        scroll.documentView = sessTable
        v.addSubview(scroll)

        return v
    }

    @objc func protoChanged() {
        refreshSessions()
    }

    @objc func filterChanged() {
        applySessFilter()
    }

    @objc func toggleAuto() {
        if autoCheck.state == .on {
            sessTimer?.invalidate()
            sessTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                self?.refreshSessions()
            }
            refreshSessions()
        } else {
            sessTimer?.invalidate()
            sessTimer = nil
        }
    }

    @objc func refreshSessions() {
        let proto = sessProto.selectedSegment == 1 ? "udp" : "tcp"
        sessLabel.stringValue = "读取中…"
        DispatchQueue.global(qos: .userInitiated).async {
            var rows = NetTool.connections(proto: proto)
            let ips = rows.compactMap { NetTool.extractIPv4($0.remote) }
            let geo = NetTool.geoFill(ips: ips)
            for i in rows.indices {
                if let ip = NetTool.extractIPv4(rows[i].remote), let g = geo[ip] {
                    rows[i].geo = g.geo
                    rows[i].isp = g.isp
                } else if let ip = NetTool.extractIPv4(rows[i].remote) {
                    rows[i].geo = ""
                }
            }
            DispatchQueue.main.async {
                self.sessAll = rows
                self.applySessFilter()
            }
        }
    }

    func applySessFilter() {
        let q = sessFilter.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty {
            sessShown = sessAll
        } else {
            sessShown = sessAll.filter {
                $0.local.lowercased().contains(q) || $0.remote.lowercased().contains(q)
                    || $0.state.lowercased().contains(q) || $0.process.lowercased().contains(q)
                    || $0.geo.lowercased().contains(q)
            }
        }
        sessTable.reloadData()
        sessLabel.stringValue = "\(sessShown.count) / \(sessAll.count) 条"
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return tableView === sessTable ? sessShown.count : 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard tableView === sessTable, let col = tableColumn, row < sessShown.count else { return nil }
        let r = sessShown[row]
        let cid = NSUserInterfaceItemIdentifier("sess_" + col.identifier.rawValue)
        var tf = tableView.makeView(withIdentifier: cid, owner: self) as? NSTextField
        if tf == nil {
            tf = NSTextField(labelWithString: "")
            tf!.identifier = cid
            tf!.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            tf!.lineBreakMode = .byTruncatingMiddle
        }
        switch col.identifier.rawValue {
        case "proto": tf!.stringValue = r.proto
        case "process": tf!.stringValue = r.process
        case "local": tf!.stringValue = r.local
        case "remote": tf!.stringValue = r.remote
        case "geo":
            let g = r.geo.isEmpty ? (NetTool.extractIPv4(r.remote) == nil ? "—" : "查询中…") : r.geo
            tf!.stringValue = g
            tf!.textColor = g == "内网 / 本机" ? .secondaryLabelColor : .labelColor
            tf!.toolTip = r.isp.isEmpty ? nil : (r.isp + "｜" + r.remote)
        default: tf!.stringValue = r.state
        }
        return tf
    }


    // ---------- ICMP 连通测试 ----------

    func buildICMPPage() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 550))
        let H = v.frame.height
        v.addSubview(lbl("目标", 16, H - 34, 40))
        icmpHost = txt("223.5.5.5", 58, H - 38, 226)
        v.addSubview(icmpHost)
        v.addSubview(lbl("次数", 296, H - 34, 40))
        icmpCount = txt("4", 338, H - 38, 54)
        v.addSubview(icmpCount)
        v.addSubview(lbl("超时ms", 402, H - 34, 56))
        icmpTimeout = txt("2000", 460, H - 38, 66)
        v.addSubview(icmpTimeout)
        icmpBtn = NSButton(title: "开始 Ping", target: self, action: #selector(runICMP))
        icmpBtn.frame = NSRect(x: 668, y: H - 40, width: 172, height: 28)
        icmpBtn.bezelStyle = .rounded
        v.addSubview(icmpBtn)

        let (s, t) = outBox(16, 16, 828, H - 68)
        icmpOut = t
        icmpOut.string = """
        ICMP 连通测试：调用系统 ping，逐包显示时延 / TTL，并附目标 IP 归属地。

        注意：不少云主机、防火墙会禁 ICMP，ping 不通不代表端口不通。
        要判断服务是否可达，请用「端口扫描」或「TCP」页。
        """
        v.addSubview(s)
        return v
    }

    @objc func runICMP() {
        guard !icmpBusy else { return }
        let host = fieldText(icmpHost)
        guard !host.isEmpty else { NSSound.beep(); return }
        let count = max(1, min(20, Int(fieldText(icmpCount)) ?? 4))
        let tmo = max(200, min(10000, Int(fieldText(icmpTimeout)) ?? 2000))
        icmpBusy = true
        icmpBtn.isEnabled = false
        icmpOut.string = "正在向 \(host) 发送 \(count) 个 ICMP 包…\n"
        DispatchQueue.global(qos: .userInitiated).async {
            let r = NetTool.run("/sbin/ping", ["-n", "-c", "\(count)", "-W", "\(tmo)", host],
                                timeout: Double(count) * (Double(tmo) / 1000.0) + 12)
            let report = NetTool.formatPing(host: host, output: r.output)
            DispatchQueue.main.async {
                self.icmpOut.string = report
                self.icmpBusy = false
                self.icmpBtn.isEnabled = true
            }
        }
    }

    // ---------- 端口扫描 ----------

    func buildScanPage() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 550))
        let H = v.frame.height
        v.addSubview(lbl("主机", 16, H - 34, 40))
        scanHost = txt("127.0.0.1", 58, H - 38, 226)
        v.addSubview(scanHost)
        v.addSubview(lbl("端口", 296, H - 34, 40))
        scanPorts = txt("22,80,443,3389,8080,1-1024", 338, H - 38, 220)
        v.addSubview(scanPorts)
        v.addSubview(lbl("超时ms", 566, H - 34, 56))
        scanTimeout = txt("1500", 624, H - 38, 42)
        v.addSubview(scanTimeout)
        scanBtn = NSButton(title: "开始扫描", target: self, action: #selector(runScan))
        scanBtn.frame = NSRect(x: 668, y: H - 40, width: 172, height: 28)
        scanBtn.bezelStyle = .rounded
        v.addSubview(scanBtn)

        let (s, t) = outBox(16, 16, 828, H - 68)
        scanOut = t
        scanOut.string = """
        端口扫描：对目标做 TCP connect 扫描（并发 64），分 open / closed / filtered 三类。

        端口支持混合写法：22,80,443,8080,1-1024（最多一次扫 3000 个）。
        filtered 表示对端或中间设备直接丢包，通常是防火墙，属正常现象。
        """
        v.addSubview(s)
        return v
    }

    @objc func runScan() {
        guard !scanBusy else { return }
        let host = fieldText(scanHost)
        guard !host.isEmpty else { NSSound.beep(); return }
        var ports = NetTool.parsePortSpec(fieldText(scanPorts))
        guard !ports.isEmpty else { NSSound.beep(); return }
        if ports.count > 3000 { ports = Array(ports.prefix(3000)) }
        let tmo = max(200, min(10000, Int(fieldText(scanTimeout)) ?? 1500))
        scanBusy = true
        scanBtn.isEnabled = false
        scanOut.string = "正在扫描 \(host) 的 \(ports.count) 个端口…（并发 64，可能需要几十秒）\n"
        DispatchQueue.global(qos: .userInitiated).async {
            let report = NetTool.scanPorts(host: host, ports: ports, timeoutMs: Int32(tmo))
            DispatchQueue.main.async {
                self.scanOut.string = report
                self.scanBusy = false
                self.scanBtn.isEnabled = true
            }
        }
    }

    // ---------- 主机扫描 ----------

    func buildHostScanPage() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 550))
        let H = v.frame.height
        v.addSubview(lbl("目标", 16, H - 34, 40))
        hostTarget = txt("", 58, H - 38, 500)
        hostTarget.placeholderString = "留空=当前网段；192.168.1.0/24；192.168.1.1-192.168.1.254；192.168.1.5"
        v.addSubview(hostTarget)
        v.addSubview(lbl("超时ms", 566, H - 34, 56))
        hostTimeout = txt("800", 624, H - 38, 42)
        v.addSubview(hostTimeout)
        hostBtn = NSButton(title: "开始扫描", target: self, action: #selector(runHostScan))
        hostBtn.frame = NSRect(x: 668, y: H - 40, width: 172, height: 28)
        hostBtn.bezelStyle = .rounded
        v.addSubview(hostBtn)

        // 进度条 + 状态文字
        hostBar = NSProgressIndicator(frame: NSRect(x: 16, y: H - 86, width: 300, height: 16))
        hostBar.style = .bar
        hostBar.isIndeterminate = false
        hostBar.minValue = 0
        hostBar.maxValue = 1
        hostBar.doubleValue = 0
        hostBar.isHidden = true
        v.addSubview(hostBar)
        hostStatus = lbl("就绪", 324, H - 87, 336)
        hostStatus.lineBreakMode = .byTruncatingTail
        v.addSubview(hostStatus)
        hostExportBtn = NSButton(title: "导出 CSV…", target: self, action: #selector(exportHostScan))
        hostExportBtn.frame = NSRect(x: 668, y: H - 90, width: 172, height: 24)
        hostExportBtn.bezelStyle = .rounded
        hostExportBtn.isEnabled = false
        v.addSubview(hostExportBtn)

        let (s, t) = outBox(16, 16, 828, H - 108)
        hostOut = t
        hostOut.string = """
        主机存活扫描：并发 Ping 网段内地址，显示每台存活主机的时延、MAC 与厂商，可导出 CSV。

        目标写法（留空 = 扫描当前网段）：
          192.168.1.0/24                      网段（CIDR）
          192.168.1.1-192.168.1.254            地址范围
          192.168.1.5,192.168.1.6              多个指定 IP
          192.168.1.5                          单个 IP
        单次最多扫描 4096 个地址；云主机 / 防火墙常禁 Ping，属正常现象。
        """
        v.addSubview(s)
        return v
    }

    @objc func runHostScan() {
        guard !hostBusy else { return }
        let raw = fieldText(hostTarget)
        guard let t = HostScan.expandTarget(raw) else {
            hostBar.isHidden = true
            hostStatus.stringValue = "目标无效：请输入网段 / 范围 / IP，或留空扫描当前网段"
            hostOut.string = "无法识别目标。支持：留空=扫描当前网段；192.168.1.0/24；192.168.1.1-192.168.1.254；192.168.1.5,192.168.1.6；192.168.1.5"
            NSSound.beep()
            return
        }
        if t.ips.isEmpty {
            hostBar.isHidden = true
            hostStatus.stringValue = "没有可扫描的地址"
            hostOut.string = "没有可扫描的地址（网段过小）。"
            NSSound.beep()
            return
        }
        if t.ips.count > 4096 {
            hostBar.isHidden = true
            hostStatus.stringValue = "地址过多（\(t.ips.count) 个，上限 4096）"
            hostOut.string = "地址过多（\(t.ips.count) 个，上限 4096）。请缩小网段或范围后重试。"
            NSSound.beep()
            return
        }
        let tmo = max(200, min(10000, Int(fieldText(hostTimeout)) ?? 800))
        let total = t.ips.count
        let started = Date()
        hostBusy = true
        hostBtn.isEnabled = false
        hostExportBtn.isEnabled = false
        hostHits = []
        hostScanNote = t.note
        hostBar.isHidden = false
        hostBar.minValue = 0
        hostBar.maxValue = Double(total)
        hostBar.doubleValue = 0
        hostStatus.stringValue = "扫描中 0 / \(total)（0%）"
        hostOut.string = "扫描范围：\(t.note)\n共 \(total) 个地址，正在并发 Ping…\n"
        DispatchQueue.global(qos: .userInitiated).async {
            let alive = HostScan.scanAlive(t.ips, timeoutMs: Int32(tmo)) { done, tot in
                self.hostBar.doubleValue = Double(done)
                let pct = tot > 0 ? Int(Double(done) * 100.0 / Double(tot)) : 100
                self.hostStatus.stringValue = "扫描中 \(done) / \(tot)（\(pct)%）"
            }
            let macs = HostScan.arpTable()
            let sorted = alive.sorted { a, b in
                let ua = SubnetCalc.parseIP(a.ip) ?? 0
                let ub = SubnetCalc.parseIP(b.ip) ?? 0
                return ua < ub
            }
            let elapsed = Date().timeIntervalSince(started)
            let sec = String(format: "%.1f", elapsed)
            var hits: [(ip: String, ms: Double, mac: String, vendor: String)] = []
            for h in sorted {
                let mac = macs[h.ip] ?? ""
                hits.append((h.ip, h.ms, mac, mac.isEmpty ? "" : HostScan.vendor(forMAC: mac)))
            }

            var out = "扫描范围：\(t.note)\n"
            out += "共 \(total) 个地址，存活 \(hits.count) 台，用时 \(sec)s\n\n"
            if hits.isEmpty {
                out += "（未发现存活主机）\n"
            } else {
                out += "  IP 地址            时延       MAC 地址           厂商\n"
                out += "  " + String(repeating: "─", count: 74) + "\n"
                for h in hits {
                    let ipCol = h.ip.padding(toLength: 15, withPad: " ", startingAt: 0)
                    let msCol = String(format: "%6.1f ms", h.ms)
                    let macCol = (h.mac.isEmpty ? "—" : h.mac).padding(toLength: 17, withPad: " ", startingAt: 0)
                    var ven = h.vendor.isEmpty ? "—" : h.vendor
                    if ven.count > 32 { ven = String(ven.prefix(31)) + "…" }
                    out += "  ✅  " + ipCol + "  " + msCol + "   " + macCol + "  " + ven + "\n"
                }
            }
            out += "\n—— 扫描完成：存活 \(hits.count) 台，用时 \(sec)s ——\n"
            DispatchQueue.main.async {
                self.hostBar.doubleValue = Double(total)
                self.hostStatus.stringValue = "扫描完成：共 \(total) 个地址，存活 \(hits.count) 台，用时 \(sec)s"
                self.hostOut.string = out
                self.hostHits = hits
                self.hostExportBtn.isEnabled = !hits.isEmpty
                self.hostBusy = false
                self.hostBtn.isEnabled = true
            }
        }
    }

    @objc func exportHostScan() {
        guard !hostHits.isEmpty else {
            hostStatus.stringValue = "还没有可导出的扫描结果"
            NSSound.beep()
            return
        }
        let panel = NSSavePanel()
        panel.title = "导出主机扫描结果"
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        panel.nameFieldStringValue = "主机扫描_\(df.string(from: Date())).csv"
        panel.allowedFileTypes = ["csv"]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var csv = "\u{FEFF}IP,时延(ms),MAC,厂商,状态\n"
        for h in hostHits {
            let ven = h.vendor.replacingOccurrences(of: ",", with: " ")
            csv += "\(h.ip),\(String(format: "%.1f", h.ms)),\(h.mac),\(ven),存活\n"
        }
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            hostStatus.stringValue = "已导出：\(url.lastPathComponent)（\(hostHits.count) 行）"
        } catch {
            hostStatus.stringValue = "导出失败：\(error.localizedDescription)"
        }
    }

    // ---------- WHOIS ----------

    func buildWhoisPage() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 550))
        let H = v.frame.height
        v.addSubview(lbl("域名 / IP", 16, H - 34, 70))
        whoisTarget = txt("8.8.8.8", 90, H - 38, 300)
        v.addSubview(whoisTarget)
        whoisBtn = NSButton(title: "查询 WHOIS", target: self, action: #selector(runWhois))
        whoisBtn.frame = NSRect(x: 668, y: H - 40, width: 172, height: 28)
        whoisBtn.bezelStyle = .rounded
        v.addSubview(whoisBtn)

        let (s, t) = outBox(16, 16, 828, H - 68)
        whoisOut = t
        whoisOut.string = """
        WHOIS：先问 whois.iana.org 找到该 IP / 域名的注册局，再沿 ReferralServer 追一层，
        输出各服务器返回的原始记录（网段、注册人、注册/更新时间等）。

        域名和 IP 都可以查；查询走 TCP 43 端口。
        """
        v.addSubview(s)
        return v
    }

    @objc func runWhois() {
        guard !whoisBusy else { return }
        let target = fieldText(whoisTarget)
        guard !target.isEmpty else { NSSound.beep(); return }
        whoisBusy = true
        whoisBtn.isEnabled = false
        whoisOut.string = "正在查询 \(target) 的 WHOIS…\n"
        DispatchQueue.global(qos: .userInitiated).async {
            let report = NetTool.whoisLookup(target)
            DispatchQueue.main.async {
                self.whoisOut.string = report
                self.whoisBusy = false
                self.whoisBtn.isEnabled = true
            }
        }
    }

    // ---------- DNS 查询 ----------

    func buildDNSPage() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 550))
        let H = v.frame.height
        v.addSubview(lbl("域名 / IP", 16, H - 34, 70))
        dnsName = txt("www.baidu.com", 90, H - 38, 210)
        v.addSubview(dnsName)
        v.addSubview(lbl("类型", 310, H - 34, 36))
        dnsType = NSPopUpButton(frame: NSRect(x: 348, y: H - 40, width: 96, height: 26), pullsDown: false)
        for t in ["A", "AAAA", "CNAME", "MX", "NS", "TXT", "SOA", "ANY"] { dnsType.addItem(withTitle: t) }
        v.addSubview(dnsType)
        v.addSubview(lbl("DNS 服务器", 456, H - 34, 78))
        dnsServer = txt("", 538, H - 38, 122)
        dnsServer.placeholderString = "留空用系统默认"
        v.addSubview(dnsServer)
        dnsBtn = NSButton(title: "开始查询", target: self, action: #selector(runDNS))
        dnsBtn.frame = NSRect(x: 668, y: H - 40, width: 172, height: 28)
        dnsBtn.bezelStyle = .rounded
        v.addSubview(dnsBtn)

        let (s, t) = outBox(16, 16, 828, H - 68)
        dnsOut = t
        dnsOut.string = """
        DNS 查询：调用系统 dig 直接问指定 DNS 服务器，显示 CNAME 链、TTL 与应答记录。

        服务器留空走系统默认；也可以填 223.5.5.5 / 8.8.8.8 做对比。
        想看解析是否被污染，就分别问国内与境外 DNS 比对结果。
        """
        v.addSubview(s)
        return v
    }

    @objc func runDNS() {
        guard !dnsBusy else { return }
        let name = fieldText(dnsName)
        guard !name.isEmpty else { NSSound.beep(); return }
        let type = dnsType.titleOfSelectedItem ?? "A"
        let server = fieldText(dnsServer)
        dnsBusy = true
        dnsBtn.isEnabled = false
        dnsOut.string = "正在查询 \(name) 的 \(type) 记录…\n"
        DispatchQueue.global(qos: .userInitiated).async {
            var args = ["+time=4", "+tries=1", "+nostats"]
            if !server.isEmpty { args.append("@" + server) }
            args.append(name)
            args.append(type)
            let r = NetTool.run("/usr/bin/dig", args, timeout: 20)
            var body = r.output
            if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                body = "（没有输出：域名不存在，或该类型没有记录）"
            }
            DispatchQueue.main.async {
                self.dnsOut.string = "服务器：\(server.isEmpty ? "系统默认" : server)    类型：\(type)\n\n" + body
                self.dnsBusy = false
                self.dnsBtn.isEnabled = true
            }
        }
    }

    // ---------- Traceroute ----------

    func buildTracePage() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 860, height: 550))
        let H = v.frame.height
        v.addSubview(lbl("目标", 16, H - 34, 40))
        traceHost = txt("www.baidu.com", 58, H - 38, 200)
        v.addSubview(traceHost)
        v.addSubview(lbl("最大跳", 268, H - 34, 50))
        traceMax = txt("20", 320, H - 38, 44)
        v.addSubview(traceMax)
        v.addSubview(lbl("单跳等待s", 372, H - 34, 70))
        traceWait = txt("1", 444, H - 38, 40)
        v.addSubview(traceWait)
        traceBtn = NSButton(title: "开始追踪", target: self, action: #selector(runTrace))
        traceBtn.frame = NSRect(x: 668, y: H - 40, width: 172, height: 28)
        traceBtn.bezelStyle = .rounded
        v.addSubview(traceBtn)

        let (s, t) = outBox(16, 16, 828, H - 68)
        traceOut = t
        traceOut.string = """
        Traceroute：逐跳列出路由器地址、平均时延与归属地 / 运营商，
        测完一跳就立刻显示一跳，归属地随后自动补上。

        星号跳（*）会额外用 ICMP 回显与 TCP 443 重测一遍，任一协议有回应就补上地址，
        三种协议都不回应的才是真过滤。
        """
        v.addSubview(s)
        return v
    }

    @objc func runTrace() {
        guard !traceBusy else { return }
        let host = fieldText(traceHost)
        guard !host.isEmpty else { NSSound.beep(); return }
        let maxHops = max(1, min(40, Int(fieldText(traceMax)) ?? 20))
        let waitSec = max(1, min(5, Int(fieldText(traceWait)) ?? 1))
        traceBusy = true
        traceBtn.isEnabled = false
        traceRows = []
        traceTail = ""
        traceNote = ""
        traceGeoPending = []
        traceSubPending = 0
        traceProcs = []
        traceFinished = false
        traceStopHop = nil
        let ip = NetTool.resolveIPv4(host) ?? ""
        traceHeader = "目标：\(host)" + (ip.isEmpty ? "" : " (\(ip))")
            + "    最多 \(maxHops) 跳，每跳 3 次探测，单跳等待 \(waitSec) s"
        traceOut.string = ""
        renderTrace()
        startTracePhase(host: host, maxHops: maxHops, waitSec: waitSec, mode: .udp, firstTTL: 1) {
            let stillEmpty = self.traceRows.contains { $0.ip.isEmpty }
            let arrived = self.traceRows.contains { $0.isTarget }
            guard stillEmpty && !arrived else {
                self.finishTrace()
                return
            }
            // 有星号跳：换 ICMP 回显与 TCP 443 两种方式补测（并行）
            let firstStar = self.traceRows.filter { $0.ip.isEmpty }.map { $0.n }.min() ?? 1
            self.traceNote = "UDP 有跳没回应，正在用 ICMP / TCP443 补测（从第 \(firstStar) 跳起）…"
            self.traceSubPending = 2
            self.renderTrace()
            self.startTracePhase(host: host, maxHops: maxHops, waitSec: waitSec,
                                 mode: .icmpEcho, firstTTL: firstStar) { self.subPhaseDone() }
            self.startTracePhase(host: host, maxHops: maxHops, waitSec: waitSec,
                                 mode: .tcp443, firstTTL: firstStar) { self.subPhaseDone() }
        }
    }

    func startTracePhase(host: String, maxHops: Int, waitSec: Int,
                         mode: NetTool.TraceMode, firstTTL: Int,
                         onDone: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            NetTool.traceRoute(host: host, maxHops: maxHops, waitSec: waitSec,
                               mode: mode, firstTTL: firstTTL,
                               onSpawn: { proc in
                                   DispatchQueue.main.async {
                                       self.traceProcs.append(proc)
                                   }
                               }) { hop in
                DispatchQueue.main.async {
                    self.mergeTraceHop(hop)
                }
            } onEnd: {
                DispatchQueue.main.async {
                    onDone()
                }
            }
        }
    }

    /// 合并同一跳的多协议结果：星号补成有地址的、已有地址的只在更短时延时替换
    func mergeTraceHop(_ hop: TraceHopInfo) {
        if let sh = traceStopHop, hop.n > sh { return }
        if let i = traceRows.firstIndex(where: { $0.n == hop.n }) {
            if traceRows[i].ip.isEmpty, !hop.ip.isEmpty {
                traceRows[i].ip = hop.ip
                traceRows[i].avg = hop.avgMs
                traceRows[i].isTarget = hop.isTarget || traceRows[i].isTarget
                traceRows[i].proto = hop.mode
                traceRows[i].geo = nil
                renderTrace()
                traceGeoFetch(hop.ip, index: i)
                if traceRows[i].isTarget { stopOnArrival(hop.n) }
                return
            }
            if !hop.ip.isEmpty, traceRows[i].ip == hop.ip, let a = traceRows[i].avg, let b = hop.avgMs, b < a {
                traceRows[i].avg = b
            }
            if hop.isTarget, !traceRows[i].isTarget, traceArrived() == false { traceRows[i].isTarget = true; stopOnArrival(hop.n) }
            else if hop.isTarget { traceRows[i].isTarget = true }
            return
        }
        traceRows.append(TraceRow(n: hop.n, ip: hop.ip, avg: hop.avgMs,
                                  isTarget: hop.isTarget, geo: nil, proto: hop.mode))
        renderTrace()
        if hop.isTarget { stopOnArrival(hop.n) }
        if !hop.ip.isEmpty {
            traceGeoFetch(hop.ip, index: traceRows.count - 1)
        }
    }

    func traceArrived() -> Bool {
        return traceRows.contains { $0.isTarget }
    }

    /// 任一协议已到目标：立刻终止其余探测进程，砍掉目标之后的跳（不再白跑到最大跳数）
    func stopOnArrival(_ hopNo: Int) {
        guard !traceFinished else { return }
        let running = traceProcs
        traceProcs = []
        for proc in running where proc.isRunning {
            proc.terminate()
        }
        traceStopHop = hopNo
        traceRows.removeAll { $0.n > hopNo }
        traceNote = "第 \(hopNo) 跳已到达目标，后面的探测已停止。"
        traceSubPending = 0
        renderTrace()
        finishTrace()
    }

    func subPhaseDone() {
        traceSubPending -= 1
        if traceSubPending <= 0 {
            if !traceArrived() { traceNote = "" }
            finishTrace()
        } else {
            traceNote = "已补测一种协议，仍在用另一种协议重试…"
            renderTrace()
        }
    }

    func finishTrace() {
        guard !traceFinished else { return }
        traceFinished = true
        traceSubPending = 0
        let real = traceRows.filter { !$0.ip.isEmpty }.count
        if traceRows.isEmpty {
            traceTail = "（traceroute 没有输出，可能目标不可达或被拦截）"
        } else if !traceRows.contains(where: { $0.isTarget }) {
            if real <= 1 {
                traceTail = "⚠️ 只有首跳可见：上游把 ICMP「TTL 超时」报文过滤了（校园网 / 企业网 / 部分运营商常见）。\n   换一个网络（如手机热点、家里宽带）再试，逐跳信息就能出来。"
            } else {
                traceTail = "⚠️ 没有走到目标，剩下的星号跳三种协议（UDP / ICMP / TCP443）都没回应，属对端或中间设备的过滤策略，不是程序问题。"
            }
        }
        renderTrace()
        traceBusy = false
        traceBtn.isEnabled = true
    }

    /// 归属地/运营商异步补列（本地地址直接标注内网）
    func traceGeoFetch(_ ip: String, index: Int) {
        if NetTool.isLocalIP(ip) { return }
        if traceGeoPending.contains(ip) { return }
        traceGeoPending.append(ip)
        DispatchQueue.global(qos: .utility).async {
            let g = NetTool.geoFill(ips: [ip])[ip]
            var text = "—"
            if let g = g {
                text = NetTool.shortGeo(g.geo, isp: g.isp)
            }
            DispatchQueue.main.async {
                self.traceGeoPending.removeAll { $0 == ip }
                if index < self.traceRows.count, self.traceRows[index].ip == ip {
                    self.traceRows[index].geo = text
                } else if let i = self.traceRows.firstIndex(where: { $0.ip == ip && $0.geo == nil }) {
                    self.traceRows[i].geo = text
                }
                self.renderTrace()
            }
        }
    }

    func renderTrace() {
        traceRows.sort { $0.n < $1.n }
        var out: [String] = []
        out.append(traceHeader)
        out.append("提示：* 表示该跳不回 ICMP（正常现象）；星号跳会自动换 ICMP / TCP443 再试，任一协议回应就补上地址。")
        if !traceNote.isEmpty { out.append(traceNote) }
        out.append("")
        out.append(tracePad("跳", 4) + tracePad("地址", 17) + tracePad("时延(均值,ms)", 16)
                 + tracePad("归属地 / 运营商", 34) + "协议")
        out.append(String(repeating: "─", count: 92))
        for h in traceRows {
            let ms = h.avg.map { String(format: "%.1f", $0) } ?? "*"
            var geoTextCol = ""
            if h.ip.isEmpty {
                geoTextCol = traceBusy ? "无响应" : "无响应（UDP/ICMP/TCP 均无）"
            } else if NetTool.isLocalIP(h.ip) {
                geoTextCol = "内网 / 本机"
            } else {
                geoTextCol = (h.geo ?? "查询中…")
            }
            var row = tracePad("\(h.n)", 4) + tracePad(h.ip.isEmpty ? "*" : h.ip, 17) + tracePad(ms, 16)
            row += tracePad(geoTextCol, 34) + (h.ip.isEmpty ? "—" : h.proto)
            if h.isTarget { row += "   ✅ 已到达" }
            out.append(row)
        }
        if !traceTail.isEmpty {
            out.append("")
            out.append(traceTail)
        }
        traceOut.string = out.joined(separator: "\n")
        traceOut.scrollToEndOfDocument(nil)
    }

    func show() {
        win.makeKeyAndOrderFront(nil)
        if sessAll.isEmpty { refreshSessions() }
        NSApp.activate(ignoringOtherApps: true)
    }
}

// ==================== 免密授权设置面板 ====================

final class SudoSettingsWindow: NSObject {
    let win: NSWindow
    let statusLabel: NSTextField
    let wakeCheck: NSButton
    var onDismiss: (() -> Void)?

    override init() {
        statusLabel = makeLabel("", size: 12, bold: true)
        wakeCheck = NSButton(checkboxWithTitle: "睡眠唤醒后自动重新应用上次场景（需开启免密授权）", target: nil, action: nil)
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 340),
                       styleMask: [.titled], backing: .buffered, defer: false)
        win.title = "免密授权"
        super.init()

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 340))
        win.contentView = content

        let title = makeLabel("一次授权，之后切换不再输入密码", size: 13, bold: true)
        title.frame = NSRect(x: 20, y: 302, width: 420, height: 20)
        content.addSubview(title)

        statusLabel.frame = NSRect(x: 20, y: 272, width: 520, height: 20)
        content.addSubview(statusLabel)

        let body = NSTextField(labelWithString:
            "原理：向 /etc/sudoers.d/ipswitcher 写入一条 sudo 规则，只放行 /usr/sbin/networksetup 这一个命令，不授予其他 sudo 权限。\n授权后程序以普通用户身份调用该命令，不再弹密码框。\n\n注意：这会降低本机当前用户的安全边界——任何以你身份运行的程序都能免密修改网络设置。\n更换程序版本后需要重新授权一次；也可以随时点「撤销授权」恢复每次输密码。")
        body.font = NSFont.systemFont(ofSize: 11.5)
        body.textColor = .secondaryLabelColor
        body.maximumNumberOfLines = 0
        body.usesSingleLineMode = false
        body.lineBreakMode = .byWordWrapping
        body.frame = NSRect(x: 20, y: 110, width: 520, height: 150)
        content.addSubview(body)

        wakeCheck.target = self
        wakeCheck.action = #selector(wakeChanged)
        wakeCheck.font = NSFont.systemFont(ofSize: 12)
        wakeCheck.frame = NSRect(x: 20, y: 76, width: 520, height: 22)
        content.addSubview(wakeCheck)

        let enableBtn = NSButton(title: "启用免密", target: self, action: #selector(enablePressed))
        enableBtn.frame = NSRect(x: 20, y: 30, width: 110, height: 32)
        enableBtn.keyEquivalent = "\r"
        content.addSubview(enableBtn)

        let disableBtn = NSButton(title: "撤销授权", target: self, action: #selector(disablePressed))
        disableBtn.frame = NSRect(x: 140, y: 30, width: 110, height: 32)
        content.addSubview(disableBtn)

        let closeBtn = NSButton(title: "关闭", target: self, action: #selector(closePressed))
        closeBtn.frame = NSRect(x: 440, y: 30, width: 100, height: 32)
        closeBtn.keyEquivalent = "\u{1b}"
        content.addSubview(closeBtn)

        win.center()
        refreshStatus()
    }

    func refreshStatus() {
        let st = ConfigStore.shared.settings
        wakeCheck.state = st.wakeReapply ? .on : .off
        if st.sudoEnabled && st.sudoVersion == AppVersion && SudoGrant.isWorking() {
            statusLabel.stringValue = "状态：已启用免密（程序版本 \(AppVersion)）"
            statusLabel.textColor = .systemGreen
        } else if st.sudoEnabled && st.sudoVersion != AppVersion {
            statusLabel.stringValue = "状态：授权属于旧版本 \(st.sudoVersion)，当前 \(AppVersion) 需重新授权"
            statusLabel.textColor = .systemOrange
        } else {
            statusLabel.stringValue = "状态：未启用（每次切换会弹一次密码）"
            statusLabel.textColor = .secondaryLabelColor
        }
    }

    @objc func wakeChanged() {
        var st = ConfigStore.shared.settings
        st.wakeReapply = (wakeCheck.state == .on)
        ConfigStore.shared.settings = st
    }

    @objc func enablePressed() {
        let a = NSAlert()
        a.messageText = "启用免密授权？"
        a.informativeText = "将写入 /etc/sudoers.d/ipswitcher，仅放行 /usr/sbin/networksetup。\n需要输入一次管理员密码完成授权。"
        a.addButton(withTitle: "启用")
        a.addButton(withTitle: "取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }

        let r = SudoGrant.install()
        if r.ok && SudoGrant.isWorking() {
            var st = ConfigStore.shared.settings
            st.sudoEnabled = true
            st.sudoVersion = AppVersion
            ConfigStore.shared.settings = st
            NSAlert.info("免密授权已启用，之后切换不再需要输入密码。")
        } else {
            NSAlert.info(r.message.isEmpty ? "授权失败（可能取消了密码输入）" : r.message, title: "授权失败")
        }
        refreshStatus()
    }

    @objc func disablePressed() {
        let a = NSAlert()
        a.messageText = "撤销免密授权？"
        a.informativeText = "将删除 /etc/sudoers.d/ipswitcher，之后每次切换都需要输入密码。"
        a.addButton(withTitle: "撤销")
        a.addButton(withTitle: "取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }

        let r = SudoGrant.uninstall()
        if r.ok {
            var st = ConfigStore.shared.settings
            st.sudoEnabled = false
            st.sudoVersion = ""
            ConfigStore.shared.settings = st
            NSAlert.info("已撤销免密授权。")
        } else {
            NSAlert.info(r.message.isEmpty ? "撤销失败（可能取消了密码输入）" : r.message, title: "撤销失败")
        }
        refreshStatus()
    }

    @objc func closePressed() {
        if let parent = win.sheetParent { parent.endSheet(win) }
        win.orderOut(nil)
        onDismiss?()
    }

    func present(asSheetOf parent: NSWindow, onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        parent.beginSheet(win) { _ in }
    }
}

// ==================== 主界面 ====================

final class AppDelegate: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {

    /// 阻止显示器睡眠的断言 ID，0 表示当前没开启
    var displayAssertion: IOPMAssertionID = 0
    var displayBtn: NSButton!

    /// 最近一次成功应用的场景（用于睡眠唤醒后自动重应用）
    var lastApplyService: String?
    var lastApplyConfigId: String?

    /// 应用配置后的自动刷新（等 DHCP 租约 / DNS 就绪）
    var postApplyTimer: Timer?
    var postApplyElapsed: Double = 0
    var postApplyStable: Int = 0


    var window: NSWindow!
    var servicePopup: NSPopUpButton!
    var currentServiceName: String?
    var serviceInfo: [String: NetTool.SvcInfo] = [:]
    var statusTextView: NSTextView!
    var table: NSTableView!
    var services: [NetService] = []
    var detailLabel: NSTextField!

    var pacCheck: NSButton!
    var toolsWindow: ToolsWindow?
    var sshManager: SSHManagerWindow?
    var pacPopup: NSPopUpButton!
    var pacHint: NSTextField!
    var pacManager: PACManagerWindow?

    var authHint: NSTextField!
    var sudoWin: SudoSettingsWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenu()
        buildWindow()
        refreshServices()
        reloadPACRow()
        refreshAuthHint()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        NotificationCenter.default.addObserver(self, selector: #selector(configsChanged),
                                               name: .init("configsChanged"), object: nil)

        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(systemDidWake),
                                                          name: NSWorkspace.didWakeNotification, object: nil)

        if ProcessInfo.processInfo.environment["IPS_DEBUG_EDITOR"] == "1",
           let last = ConfigStore.shared.configs.last {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self.presentEditor(for: last, at: nil)
            }
        }
        if ProcessInfo.processInfo.environment["IPS_DEBUG_PAC"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self.managePAC()
            }
        }
        if ProcessInfo.processInfo.environment["IPS_DEBUG_TOOLS"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self.openTools()
            }
        }
        if ProcessInfo.processInfo.environment["IPS_DEBUG_SSH"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self.openSSHManager()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// 睡眠唤醒后自动重新应用上次场景，解决静态 IP 唤醒后接口/路由未自动恢复导致断网的问题
    @objc func systemDidWake() {
        guard ConfigStore.shared.settings.wakeReapply else { return }
        guard let svc = lastApplyService, let cid = lastApplyConfigId else { return }
        guard let cfg = ConfigStore.shared.configs.first(where: { $0.id == cid }) else { return }
        guard SudoGrant.effective() else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.statusTextView?.string = "🔔 已从睡眠唤醒：未开启免密授权，已跳过自动重应用（可手动点「应用此配置」）。"
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            let pacURL = ConfigStore.shared.pacProfile(id: cfg.pacId)?.url
            let script = NetTool.applyScript(cfg, service: svc, pacURL: pacURL, useSudo: true)
            DispatchQueue.global().async {
                let result = NetTool.executeScript(script, useSudo: true)
                DispatchQueue.main.async {
                    if result.ok {
                        self.statusTextView?.string = "🔔 已从睡眠唤醒，自动重新应用「\(cfg.name)」到 \(svc)"
                        self.loadServiceInfo()
                        self.reloadPACRow()
                        self.updateStatus()
                        self.startPostApplyRefresh()
                    } else {
                        let msg = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                        self.statusTextView?.string = "🔔 唤醒后自动重应用失败：\(msg.isEmpty ? "执行失败" : msg)"
                    }
                }
            }
        }
    }

    func setupMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 IP 切换器", action: #selector(about), keyEquivalent: "")
        appMenu.addItem(withTitle: "免密授权设置…", action: #selector(openSudoSettings), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出 IP 切换器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // 编辑菜单：没有它，输入框里的 ⌘C / ⌘V / ⌘A 全都没有响应（粘贴失效的根因）
        let editItem = NSMenuItem()
        main.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        NSApp.mainMenu = main
    }

    @objc func about() {
        NSAlert.info("一个用于快速切换网络场景的本地工具。\n版本 \(AppVersion)\n支持自动获取/静态 IP、多套场景，以及独立的 PAC 自动代理（可预定义多套、单独开关）。\n\n配置文件：\(ConfigStore.shared.storePath)", title: "IP 切换器")
    }

    func buildWindow() {
        let W: CGFloat = 1120
        let visible = NSScreen.main?.visibleFrame.height ?? 860
        let H = min(780, max(640, visible - 40))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: W, height: H),
                          styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "IP 切换器"
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        window.contentView = content

        let titleLabel = makeLabel("网络服务", size: 12, bold: true)
        titleLabel.frame = NSRect(x: 24, y: H - 46, width: 70, height: 20)
        content.addSubview(titleLabel)

        servicePopup = NSPopUpButton(frame: NSRect(x: 100, y: H - 52, width: 360, height: 28), pullsDown: false)
        servicePopup.font = NSFont.systemFont(ofSize: 12)
        servicePopup.target = self
        servicePopup.action = #selector(serviceChanged)
        content.addSubview(servicePopup)

        let refreshBtn = NSButton(title: "刷新状态", target: self, action: #selector(refreshServices))
        refreshBtn.frame = NSRect(x: 468, y: H - 52, width: 92, height: 28)
        refreshBtn.bezelStyle = .rounded
        content.addSubview(refreshBtn)

        // 常亮开关：开启后阻止显示器进入睡眠，按钮变绿提示
        displayBtn = NSButton(title: "☀ 屏幕常亮", target: self, action: #selector(toggleDisplayAwake))
        displayBtn.frame = NSRect(x: 568, y: H - 52, width: 128, height: 28)
        displayBtn.bezelStyle = .rounded
        displayBtn.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        content.addSubview(displayBtn)

        // SSH 配置管理入口，紧邻网络工具箱
        let sshBtn = NSButton(title: "🔑 SSH 配置", target: self, action: #selector(openSSHManager))
        sshBtn.frame = NSRect(x: 704, y: H - 52, width: 112, height: 28)
        sshBtn.bezelStyle = .rounded
        sshBtn.bezelColor = NSColor.controlAccentColor.withAlphaComponent(0.22)
        sshBtn.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        content.addSubview(sshBtn)

        // 网络工具箱入口（原「工具…」上移并加宽、加底色，更容易找到）
        let toolsBtn = NSButton(title: "🛠 网络工具箱", target: self, action: #selector(openTools))
        toolsBtn.frame = NSRect(x: 824, y: H - 52, width: 150, height: 28)
        toolsBtn.bezelStyle = .rounded
        toolsBtn.bezelColor = NSColor.controlAccentColor.withAlphaComponent(0.22)
        toolsBtn.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        content.addSubview(toolsBtn)

        let autoHint = NSTextField(labelWithString: "")
        autoHint.attributedStringValue = {
            let a = NSMutableAttributedString()
            a.append(NSAttributedString(string: "● ", attributes: [
                .foregroundColor: NSColor.systemGreen,
                .font: NSFont.systemFont(ofSize: 11),
            ]))
            a.append(NSAttributedString(string: "为当前出口", attributes: [
                .foregroundColor: NSColor.secondaryLabelColor,
                .font: NSFont.systemFont(ofSize: 11),
            ]))
            return a
        }()
        autoHint.frame = NSRect(x: 982, y: H - 46, width: 132, height: 18)
        autoHint.alignment = .right
        content.addSubview(autoHint)

        let box = NSBox(frame: NSRect(x: 24, y: H - 252, width: W - 48, height: 190))
        box.boxType = .custom
        box.cornerRadius = 6
        box.fillColor = NSColor.controlBackgroundColor
        box.borderColor = NSColor.separatorColor
        box.borderWidth = 1
        box.titlePosition = .noTitle
        content.addSubview(box)

        let statusScroll = NSScrollView(frame: NSRect(x: 10, y: 10, width: W - 68, height: 170))
        statusScroll.hasVerticalScroller = true
        statusScroll.autohidesScrollers = true
        statusScroll.drawsBackground = false
        statusScroll.borderType = .noBorder

        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: W - 68, height: 170))
        tv.string = "正在读取网络状态…"
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        tv.textColor = .secondaryLabelColor
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        statusScroll.documentView = tv
        box.contentView?.addSubview(statusScroll)
        statusTextView = tv

        let listTitle = makeLabel("场景配置", size: 12, bold: true)
        listTitle.frame = NSRect(x: 24, y: H - 290, width: 100, height: 20)
        content.addSubview(listTitle)

        let listHint = makeLabel("双击一行可直接应用", size: 11, color: .secondaryLabelColor)
        listHint.frame = NSRect(x: 110, y: H - 288, width: 220, height: 18)
        content.addSubview(listHint)

        // PAC 独立控制行
        let pacTitle = makeLabel("PAC 自动代理", size: 12, bold: true)
        pacTitle.frame = NSRect(x: 24, y: H - 324, width: 100, height: 20)
        content.addSubview(pacTitle)

        pacCheck = NSButton(checkboxWithTitle: "启用", target: self, action: #selector(pacCheckChanged))
        pacCheck.frame = NSRect(x: 122, y: H - 326, width: 60, height: 22)
        content.addSubview(pacCheck)

        pacPopup = NSPopUpButton(frame: NSRect(x: 186, y: H - 328, width: 270, height: 28), pullsDown: false)
        pacPopup.target = self
        pacPopup.action = #selector(pacSelectionChanged)
        content.addSubview(pacPopup)

        let pacApply = NSButton(title: "应用 PAC", target: self, action: #selector(applyPACOnly))
        pacApply.frame = NSRect(x: 464, y: H - 328, width: 96, height: 28)
        content.addSubview(pacApply)

        let pacManage = NSButton(title: "管理 PAC…", target: self, action: #selector(managePAC))
        pacManage.frame = NSRect(x: 568, y: H - 328, width: 110, height: 28)
        content.addSubview(pacManage)

        pacHint = makeLabel("", size: 11, color: .tertiaryLabelColor)
        pacHint.frame = NSRect(x: 688, y: H - 324, width: 320, height: 18)
        pacHint.lineBreakMode = .byTruncatingTail
        content.addSubview(pacHint)

        let scroll = NSScrollView(frame: NSRect(x: 24, y: 120, width: W - 48, height: H - 470))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder

        table = NSTableView()
        table.rowHeight = 28
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClickedRow)
        table.allowsMultipleSelection = false

        let cols: [(String, String, CGFloat)] = [
            ("name", "场景名称", 250),
            ("mode", "获取方式", 100),
            ("ip", "IP / 掩码", 215),
            ("gateway", "网关", 155),
            ("pac", "PAC 代理", 255)
        ]
        for (id, title, w) in cols {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.width = w
            table.addTableColumn(col)
        }

        scroll.documentView = table
        content.addSubview(scroll)

        detailLabel = makeLabel("", size: 11, color: .secondaryLabelColor)
        detailLabel.frame = NSRect(x: 26, y: 98, width: W - 52, height: 16)
        content.addSubview(detailLabel)

        let applyBtn = NSButton(title: "应用此配置", target: self, action: #selector(applySelected))
        applyBtn.frame = NSRect(x: 24, y: 44, width: 130, height: 34)
        applyBtn.bezelStyle = .rounded
        applyBtn.keyEquivalent = "\r"
        content.addSubview(applyBtn)

        let addBtn = NSButton(title: "新建", target: self, action: #selector(addConfig))
        addBtn.frame = NSRect(x: 166, y: 44, width: 78, height: 34)
        content.addSubview(addBtn)

        let editBtn = NSButton(title: "编辑", target: self, action: #selector(editConfig))
        editBtn.frame = NSRect(x: 250, y: 44, width: 78, height: 34)
        content.addSubview(editBtn)

        let dupBtn = NSButton(title: "复制", target: self, action: #selector(duplicateConfig))
        dupBtn.frame = NSRect(x: 334, y: 44, width: 78, height: 34)
        content.addSubview(dupBtn)

        let delBtn = NSButton(title: "删除", target: self, action: #selector(deleteConfig))
        delBtn.frame = NSRect(x: 418, y: 44, width: 78, height: 34)
        content.addSubview(delBtn)

        authHint = makeLabel("", size: 11, color: .tertiaryLabelColor)
        authHint.frame = NSRect(x: 512, y: 52, width: 250, height: 18)
        content.addSubview(authHint)

        let sudoBtn = NSButton(title: "授权设置…", target: self, action: #selector(openSudoSettings))
        sudoBtn.frame = NSRect(x: 780, y: 44, width: 236, height: 34)
        content.addSubview(sudoBtn)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { ConfigStore.shared.configs.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let col = tableColumn, row < ConfigStore.shared.configs.count else { return nil }
        let c = ConfigStore.shared.configs[row]
        let cellId = NSUserInterfaceItemIdentifier("cell_" + col.identifier.rawValue)
        var tf = tableView.makeView(withIdentifier: cellId, owner: self) as? NSTextField
        if tf == nil {
            tf = NSTextField(labelWithString: "")
            tf!.identifier = cellId
            tf!.font = NSFont.systemFont(ofSize: 12)
            tf!.lineBreakMode = .byTruncatingTail
        }
        switch col.identifier.rawValue {
        case "name":    tf!.stringValue = c.name
        case "mode":    tf!.stringValue = c.modeTitle
        case "ip":      tf!.stringValue = c.ipSummary
        case "gateway": tf!.stringValue = c.mode == "dhcp" ? "—" : (c.gateway.isEmpty ? "—" : c.gateway)
        case "pac":
            tf!.stringValue = c.pacSummary
            tf!.textColor = c.pacEnabled ? .labelColor : .secondaryLabelColor
        default:        tf!.stringValue = ""
        }
        return tf
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateDetail()
    }

    func updateDetail() {
        let row = table.selectedRow
        if row >= 0 && row < ConfigStore.shared.configs.count {
            detailLabel.stringValue = ConfigStore.shared.configs[row].detailLine
        } else {
            detailLabel.stringValue = ""
        }
    }

    @objc func configsChanged() {
        table.reloadData()
        if table.selectedRow < 0, ConfigStore.shared.configs.count > 0 {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        updateDetail()
        reloadPACRow()
    }

    @objc func refreshServices() {
        let all = NetTool.services()
        var phys = all.filter { $0.device.hasPrefix("en") }
        if phys.isEmpty { phys = all }
        services = phys

        var map: [String: NetTool.SvcInfo] = [:]
        for s in services { map[s.name] = NetTool.info(service: s.name, device: s.device) }
        serviceInfo = map

        if currentServiceName == nil || !services.contains(where: { $0.name == currentServiceName }) {
            currentServiceName = pickDefault()?.name
        }
        rebuildServicePopup()
        updateStatus()
        reloadPACRow()
    }

    func isWifi(_ s: NetService) -> Bool {
        let n = s.name.lowercased()
        return n.contains("wi-fi") || n.contains("wifi") || n.contains("wlan")
    }

    /// 默认选中：物理链路已连接 → 有 IP → WiFi 网卡 → 第一块
    func pickDefault() -> NetService? {
        if let u = services.first(where: { serviceInfo[$0.name]?.up == true }) { return u }
        if let i = services.first(where: { serviceInfo[$0.name]?.ip != "—" }) { return i }
        if let w = services.first(where: { isWifi($0) }) { return w }
        return services.first
    }

    /// 重建网卡下拉：只保留物理网卡，一次展开全部，当前出口排第一并带 ● 标记
    func rebuildServicePopup() {
        guard let popup = servicePopup else { return }
        let active = NetTool.defaultDevice()
        services.sort { a, b in
            let ua = serviceInfo[a.name]?.up ?? false
            let ub = serviceInfo[b.name]?.up ?? false
            if ua != ub { return ua }
            let ia = serviceInfo[a.name]?.ip != "—"
            let ib = serviceInfo[b.name]?.ip != "—"
            if ia != ib { return ia }
            return a.device == active && b.device != active
        }
        popup.removeAllItems()
        if services.isEmpty {
            popup.addItem(withTitle: "未找到物理网卡")
            popup.isEnabled = false
            return
        }
        popup.isEnabled = true
        popup.menu?.minimumWidth = 360
        for s in services {
            let item = NSMenuItem(title: serviceTitle(s, active: active), action: nil, keyEquivalent: "")
            item.attributedTitle = styledServiceTitle(s, active: active)
            item.representedObject = s.name
            popup.menu?.addItem(item)
        }
        if let n = currentServiceName, let idx = services.firstIndex(where: { $0.name == n }) {
            popup.selectItem(at: idx)
        } else {
            currentServiceName = pickDefault()?.name ?? services[0].name
            popup.selectItem(at: 0)
        }
        loadServiceInfo()
    }

    /// 菜单里显示的富文本标题：当前出口前的圆点用绿色
    func styledServiceTitle(_ s: NetService, active: String?) -> NSAttributedString {
        var base = s.device.isEmpty ? s.name : "\(s.name)（\(s.device)）"
        if let i = serviceInfo[s.name] {
            base += " · \(i.mode)"
            if i.up { base += i.ip == "—" ? " · 已连接（无 IP）" : " · \(i.ip)" }
            else { base += " · 未连接" }
        } else {
            base += " · 读取中…"
        }
        let out = NSMutableAttributedString()
        let font = NSFont.systemFont(ofSize: 12)
        if let a = active, s.device == a {
            out.append(NSAttributedString(string: "● ", attributes: [
                .foregroundColor: NSColor.systemGreen,
                .font: font,
            ]))
        }
        out.append(NSAttributedString(string: base, attributes: [
            .foregroundColor: NSColor.labelColor,
            .font: font,
        ]))
        return out
    }

    func serviceTitle(_ s: NetService, active: String?) -> String {
        var t = s.device.isEmpty ? s.name : "\(s.name)（\(s.device)）"
        if let i = serviceInfo[s.name] {
            t += " · \(i.mode)"
            if i.up { t += i.ip == "—" ? " · 已连接（无 IP）" : " · \(i.ip)" }
            else { t += " · 未连接" }
        } else {
            t += " · 读取中…"
        }
        if let a = active, s.device == a { t = "● " + t }
        return t
    }

    /// 后台采集每个网卡的获取方式 / IP / 链路状态，回来后只更新菜单标题
    func loadServiceInfo() {
        let list = services.map { ($0.name, $0.device) }
        guard !list.isEmpty else { return }
        DispatchQueue.global().async {
            var map: [String: NetTool.SvcInfo] = [:]
            for (n, d) in list { map[n] = NetTool.info(service: n, device: d) }
            DispatchQueue.main.async {
                self.serviceInfo = map
                self.applyServiceTitles()
            }
        }
    }

    func applyServiceTitles() {
        guard let menu = servicePopup.menu, menu.items.count == services.count else { return }
        let active = NetTool.defaultDevice()
        for (i, s) in services.enumerated() {
            menu.items[i].title = serviceTitle(s, active: active)
            menu.items[i].attributedTitle = styledServiceTitle(s, active: active)
        }
    }

    @objc func serviceChanged() {
        guard let name = servicePopup.selectedItem?.representedObject as? String,
              let s = services.first(where: { $0.name == name }) else { return }
        currentServiceName = s.name
        postApplyTimer?.invalidate()
        postApplyTimer = nil
        updateStatus()
        reloadPACRow()
    }

    var currentService: String? { currentServiceName }

    func updateStatus(onResult: ((String) -> Void)? = nil) {
        guard let svc = currentService else {
            statusTextView.string = "未找到可用网络服务"
            onResult?("")
            return
        }
        DispatchQueue.global().async {
            let dev = self.services.first(where: { $0.name == svc })?.device ?? ""
            let text = NetTool.status(service: svc, device: dev)
            DispatchQueue.main.async {
                guard self.currentService == svc else { onResult?(""); return }
                self.statusTextView.string = text
                self.statusTextView.scrollToBeginningOfDocument(nil)
                onResult?(text)
            }
        }
    }

    /// 应用配置后自动轮询刷新状态。
    /// 切到 DHCP 后系统通常 2~6 秒才拿到租约，以前只在 1.5 秒刷新一次，
    /// 读到的是租约未到时的空状态（IP / 掩码 / 路由器 / DNS 全显示 —）且之后不再更新。
    /// 现在每 0.5 秒刷新一次：拿到 IP 后再等 3 拍（约 1.5 秒，让 DNS / 搜索域跟上）停止，最长 20 秒。
    func startPostApplyRefresh() {
        postApplyTimer?.invalidate()
        postApplyElapsed = 0
        postApplyStable = 0
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            self.postApplyElapsed += 0.5
            self.loadServiceInfo()
            self.updateStatus { [weak self] text in
                guard let self = self else { return }
                let missing = text.isEmpty || text.contains("IP 地址：—")
                if missing { self.postApplyStable = 0 } else { self.postApplyStable += 1 }
                let settled = !missing && self.postApplyStable >= 3
                let timedOut = self.postApplyElapsed >= 20
                guard settled || timedOut else { return }
                timer.invalidate()
                if self.postApplyTimer === timer { self.postApplyTimer = nil }
                if timedOut {
                    var linkDown = false
                    if let dev = self.services.first(where: { $0.name == self.currentService })?.device, !dev.isEmpty {
                        linkDown = NetTool.run("/sbin/ifconfig", [dev], timeout: 5).output.contains("status: inactive")
                    }
                    if missing && linkDown {
                        self.statusTextView.string += "\n\n⚠️ 已等待 20 秒仍未获取到地址：网卡未连接，请检查网线 / Wi-Fi。"
                    } else if missing {
                        self.statusTextView.string += "\n\n⚠️ 已等待 20 秒仍未获取到地址：请检查该网络是否有 DHCP 服务（或点「刷新状态」重试）。"
                    }
                }
            }
        }
        postApplyTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    // MARK: 免密授权

    func refreshAuthHint() {
        let st = ConfigStore.shared.settings
        if SudoGrant.effective() {
            authHint.stringValue = "当前：已启用免密（\(AppVersion)）"
            authHint.textColor = .systemGreen
        } else if st.sudoEnabled && st.sudoVersion != AppVersion {
            authHint.stringValue = "当前：版本已更新，需重新授权"
            authHint.textColor = .systemOrange
        } else {
            authHint.stringValue = "当前：每次切换需输入密码"
            authHint.textColor = .tertiaryLabelColor
        }
    }

    /// 显示器常亮：用 IOPMAssertion 阻止空闲睡眠，不依赖子进程，退出时自动释放
    @objc func toggleDisplayAwake() {
        if displayAssertion != 0 {
            IOPMAssertionRelease(displayAssertion)
            displayAssertion = 0
            displayBtn.title = "☀ 屏幕常亮"
            displayBtn.bezelColor = nil
            statusTextView?.string = "已关闭屏幕常亮，显示器可按系统设置自动休眠。"
            return
        }
        var aid: IOPMAssertionID = 0
        let r = IOPMAssertionCreateWithName("PreventUserIdleDisplaySleep" as CFString,
                                           IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "IP 切换器：保持显示器常亮" as CFString,
                                           &aid)
        if r == kIOReturnSuccess {
            displayAssertion = aid
            displayBtn.title = "☀ 常亮中 · 点此关闭"
            displayBtn.bezelColor = NSColor.systemGreen.withAlphaComponent(0.45)
            statusTextView?.string = "已开启屏幕常亮：显示器不会自动休眠（合盖仍会休眠）。"
        } else {
            NSSound.beep()
            statusTextView?.string = "开启屏幕常亮失败（IOPMAssertion 返回 \(r)）。"
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if displayAssertion != 0 {
            IOPMAssertionRelease(displayAssertion)
            displayAssertion = 0
        }
    }

    @objc func openTools() {
        if toolsWindow == nil { toolsWindow = ToolsWindow() }
        toolsWindow?.show()
    }

    @objc func openSSHManager() {
        if sshManager == nil { sshManager = SSHManagerWindow() }
        sshManager?.show()
    }

    @objc func openSudoSettings() {
        let w = SudoSettingsWindow()
        sudoWin = w
        w.present(asSheetOf: window) { [weak self] in
            self?.sudoWin = nil
            self?.refreshAuthHint()
        }
    }

    // MARK: PAC 独立控制

    func reloadPACRow() {
        let pacs = ConfigStore.shared.pacs
        pacPopup.removeAllItems()
        pacPopup.addItem(withTitle: "（未选择）")
        for p in pacs { pacPopup.addItem(withTitle: p.name) }

        let st = ConfigStore.shared.settings
        if let idx = pacs.firstIndex(where: { $0.id == st.pacId }) {
            pacPopup.selectItem(at: idx + 1)
        } else {
            pacPopup.selectItem(at: 0)
        }
        pacCheck.state = st.pacEnabled ? .on : .off

        guard let svc = currentService else {
            pacHint.stringValue = ""
            return
        }
        DispatchQueue.global().async {
            let state = NetTool.pacState(service: svc)
            DispatchQueue.main.async {
                if state.url.isEmpty {
                    self.pacHint.stringValue = "系统当前：未设置 PAC"
                } else {
                    self.pacHint.stringValue = "系统当前：\(state.enabled ? "已启用" : "已关闭")  \(state.url)"
                }
            }
        }
    }

    @objc func pacCheckChanged() {
        var st = ConfigStore.shared.settings
        st.pacEnabled = pacCheck.state == .on
        if st.pacEnabled && st.pacId.isEmpty {
            if let first = ConfigStore.shared.pacs.first {
                st.pacId = first.id
                pacPopup.selectItem(at: 1)
            }
        }
        ConfigStore.shared.settings = st
        table.reloadData()
        updateDetail()
    }

    @objc func pacSelectionChanged() {
        var st = ConfigStore.shared.settings
        let sel = pacPopup.indexOfSelectedItem
        st.pacId = sel <= 0 ? "" : ConfigStore.shared.pacs[sel - 1].id
        ConfigStore.shared.settings = st
        table.reloadData()
        updateDetail()
    }

    @objc func managePAC() {
        let mgr = PACManagerWindow()
        pacManager = mgr
        mgr.present(asSheetOf: window) { [weak self] in
            self?.pacManager = nil
            self?.reloadPACRow()
            self?.table.reloadData()
            self?.updateDetail()
        }
    }

    func selectedPACURL() -> String? {
        let st = ConfigStore.shared.settings
        if let p = ConfigStore.shared.pacProfile(id: st.pacId) { return p.url }
        return nil
    }

    @objc func applyPACOnly() {
        guard let svc = currentService else { NSAlert.info("未找到可用的网络服务"); return }
        let enable = pacCheck.state == .on
        let url = selectedPACURL()

        if enable && (url == nil || url!.isEmpty) {
            NSAlert.info("已勾选启用 PAC，但没有可用的 PAC 地址。\n请先在「管理 PAC…」中添加，再在下拉框中选择。")
            return
        }

        postApplyTimer?.invalidate()
        postApplyTimer = nil
        let useSudo = SudoGrant.effective()
        let script = NetTool.pacScript(service: svc, url: url, enable: enable, useSudo: useSudo)

        statusTextView.string = useSudo ? "正在应用 PAC 设置…" : "正在应用 PAC 设置，请在系统弹窗输入管理员密码…"
        DispatchQueue.global().async {
            let result = NetTool.executeScript(script, useSudo: useSudo)
            DispatchQueue.main.async {
                if result.ok {
                    self.statusTextView.string = enable
                        ? "✅ 已为 \(svc) 启用 PAC：\(url ?? "")"
                        : "✅ 已关闭 \(svc) 的 PAC 自动代理"
                    self.reloadPACRow()
                    self.loadServiceInfo()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        self.updateStatus()
                        self.loadServiceInfo()
                    }
                } else {
                    let out = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                    NSAlert.info(out.isEmpty ? "操作失败（可能取消了授权）" : out, title: "PAC 设置失败")
                    self.updateStatus()
                    self.reloadPACRow()
                }
            }
        }
    }

    // MARK: 场景操作

    @objc func doubleClickedRow() {
        if table.clickedRow >= 0 { applySelected() }
    }

    @objc func applySelected() {
        let row = table.selectedRow
        guard row >= 0 && row < ConfigStore.shared.configs.count else {
            NSAlert.info("请先在列表中选择一个场景配置"); return
        }
        guard let svc = currentService else {
            NSAlert.info("未找到可用的网络服务"); return
        }
        let cfg = ConfigStore.shared.configs[row]

        if cfg.pacEnabled && ConfigStore.shared.pacProfile(id: cfg.pacId) == nil {
            NSAlert.info("这个场景启用了 PAC，但关联的 PAC 配置已被删除。\n请编辑场景重新选择 PAC。")
            return
        }

        let pacURL = ConfigStore.shared.pacProfile(id: cfg.pacId)?.url
        postApplyTimer?.invalidate()
        postApplyTimer = nil
        let useSudo = SudoGrant.effective()
        let script = NetTool.applyScript(cfg, service: svc, pacURL: pacURL, useSudo: useSudo)

        statusTextView.string = useSudo ? "正在应用配置…" : "正在应用配置，请在系统弹窗中输入管理员密码…"
        DispatchQueue.global().async {
            let result = NetTool.executeScript(script, useSudo: useSudo)
            DispatchQueue.main.async {
                if result.ok {
                    self.statusTextView.string = "✅ 已应用「\(cfg.name)」到 \(svc)"
                    self.lastApplyService = svc
                    self.lastApplyConfigId = cfg.id
                    self.reloadPACRow()
                    self.loadServiceInfo()
                    self.updateStatus()
                    self.startPostApplyRefresh()
                } else {
                    let msg = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                    let tip = msg.isEmpty
                        ? (useSudo ? "执行失败，免密授权可能已失效，可在「免密授权设置…」里重新授权。" : "未知错误（可能取消了授权）")
                        : msg
                    self.statusTextView.string = "❌ 应用失败\n" + tip
                    NSAlert.info(tip, title: "应用失败")
                }
            }
        }
    }

    @objc func addConfig() {
        presentEditor(for: NetConfig(name: "新场景 \(ConfigStore.shared.configs.count + 1)"), at: nil)
    }

    @objc func editConfig() {
        let row = table.selectedRow
        guard row >= 0 else { NSAlert.info("请先选择一个配置"); return }
        presentEditor(for: ConfigStore.shared.configs[row], at: row)
    }

    func presentEditor(for cfg: NetConfig, at index: Int?) {
        let editor = ConfigEditor(config: cfg)
        objc_setAssociatedObject(editor.win, "editorRef", editor, .OBJC_ASSOCIATION_RETAIN)
        editor.onDone = { newCfg in
            guard let c = newCfg else { return }
            var list = ConfigStore.shared.configs
            if let idx = index, idx < list.count {
                list[idx] = c
            } else {
                list.append(c)
            }
            ConfigStore.shared.configs = list
            self.reloadPACRow()
            self.table.reloadData()
            let target = index ?? (ConfigStore.shared.configs.count - 1)
            if target >= 0 && target < ConfigStore.shared.configs.count {
                self.table.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
                self.updateDetail()
            }
        }
        window.beginSheet(editor.win) { _ in }
    }

    @objc func duplicateConfig() {
        let row = table.selectedRow
        guard row >= 0 else { NSAlert.info("请先选择一个配置"); return }
        var copy = ConfigStore.shared.configs[row]
        copy.id = UUID().uuidString
        copy.name = copy.name + " 副本"
        var list = ConfigStore.shared.configs
        list.insert(copy, at: row + 1)
        ConfigStore.shared.configs = list
        table.selectRowIndexes(IndexSet(integer: row + 1), byExtendingSelection: false)
    }

    @objc func deleteConfig() {
        let row = table.selectedRow
        guard row >= 0 else { NSAlert.info("请先选择一个配置"); return }
        let c = ConfigStore.shared.configs[row]
        let a = NSAlert()
        a.messageText = "删除配置「\(c.name)」？"
        a.informativeText = "此操作不可撤销。"
        a.addButton(withTitle: "删除")
        a.addButton(withTitle: "取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        var list = ConfigStore.shared.configs
        list.remove(at: row)
        ConfigStore.shared.configs = list
    }
}

// ==================== 启动 ====================

// 无界面自检：--ssh-selftest
// 只操作临时文件，不碰真实 ~/.ssh/config；校验解析、写回、ssh -G 解析
// 真实写入测试用：--ssh-append <别名> <主机> [端口] [用户]   /   --ssh-remove <别名>
if let idx = CommandLine.arguments.firstIndex(of: "--ssh-append"), idx + 2 < CommandLine.arguments.count {
    let alias = CommandLine.arguments[idx + 1]
    let host = CommandLine.arguments[idx + 2]
    let cfg = SSHConfig.shared
    cfg.load()
    if cfg.entries.contains(where: { $0.aliasList().contains(alias) }) {
        print("别名已存在：\(alias)"); exit(3)
    }
    let e = SSHEntry()
    e.aliases = alias
    e.hostName = host
    if idx + 3 < CommandLine.arguments.count { e.port = CommandLine.arguments[idx + 3] }
    if idx + 4 < CommandLine.arguments.count { e.user = CommandLine.arguments[idx + 4] }
    cfg.append(e)
    let r = cfg.save()
    print(r.message)
    print(cfg.verifyText(alias: alias))
    exit(r.ok ? 0 : 4)
}

if let idx = CommandLine.arguments.firstIndex(of: "--ssh-remove"), idx + 1 < CommandLine.arguments.count {
    let alias = CommandLine.arguments[idx + 1]
    let cfg = SSHConfig.shared
    cfg.load()
    guard let e = cfg.entries.first(where: { $0.aliasList().contains(alias) }) else {
        print("未找到：\(alias)"); exit(5)
    }
    cfg.remove(e)
    let r = cfg.save()
    print(r.message)
    exit(r.ok ? 0 : 6)
}

// DNS 解析自检：--net-dns-selftest（用样例 scutil 文本验证解析逻辑）
if CommandLine.arguments.contains("--net-dns-selftest") {
    var fails = 0
    func check(_ ok: Bool, _ name: String, _ d: String = "") {
        print((ok ? "PASS  " : "FAIL  ") + name + (d.isEmpty ? "" : "  →  " + d))
        if !ok { fails += 1 }
    }
    let sample = """
    DNS configuration

    resolver #1
      nameserver[0] : 192.168.168.241
      nameserver[1] : 10.7.7.102
      if_index : 14 (en0)
      flags    : Request A records
      reach    : 0x00020002 (Reachable,Directly Reachable Address)
      search domain[0] : corp.example.com
      search domain[1] : lab.example.com

    resolver #2
      domain   : local
      options  : mdns

    resolver #3
      nameserver[0] : 10.91.140.1
      if_index : 20 (en1)
    """
    let ns0 = NetTool.dnsFromScutil(sample, device: "en0")
    check(ns0 == ["192.168.168.241", "10.7.7.102"], "按设备取 nameserver", ns0.joined(separator: ","))
    let ns1 = NetTool.dnsFromScutil(sample, device: "en1")
    check(ns1 == ["10.91.140.1"], "另一块网卡不串数据", ns1.joined(separator: ","))
    let nsMissing = NetTool.dnsFromScutil(sample, device: "en9")
    check(nsMissing.isEmpty, "没匹配到设备时返回空", "\(nsMissing.count)")
    let sd = NetTool.searchDomainsFromScutil(sample)
    check(sd == ["corp.example.com", "lab.example.com"], "取系统搜索域", sd.joined(separator: ","))
    print(fails == 0 ? "全部通过" : "失败 \(fails) 项")
    exit(fails == 0 ? 0 : 1)
}

// 网卡/DNS 自检：--net-dns <服务名>   打印该服务的详情文本（含 DNS 来源）
if let idx = CommandLine.arguments.firstIndex(of: "--net-dns"),
   idx + 1 < CommandLine.arguments.count {
    let svc = CommandLine.arguments[idx + 1]
    let dev = NetTool.deviceFor(service: svc)
    print("服务：\(svc)  设备：\(dev.isEmpty ? "—" : dev)")
    print(NetTool.status(service: svc, device: dev))
    exit(0)
}

// 密码自检用：--ssh-set-password <别名> <密码>（空密码=删除）
if let idx = CommandLine.arguments.firstIndex(of: "--ssh-set-password"),
   idx + 2 < CommandLine.arguments.count {
    let alias = CommandLine.arguments[idx + 1]
    let pw = CommandLine.arguments[idx + 2]
    SSHPasswordStore.shared.set(pw, for: alias)
    print(pw.isEmpty ? "已清除密码：\(alias)" : "已保存密码：\(alias)")
    exit(0)
}

// 只读校对：--ssh-roundtrip <文件>  解析后原样写回并与原文比对，不写盘
if let idx = CommandLine.arguments.firstIndex(of: "--ssh-roundtrip"),
   idx + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[idx + 1]
    let cfg = SSHConfig.shared
    cfg.overridePath = path
    cfg.load()
    print("文件：\(path)")
    for e in cfg.entries {
        print("Host \(e.aliases)  →  hostName=\(e.hostName)  user=\(e.user)  port=\(e.port.isEmpty ? "22" : e.port)  extra=\(e.extra.count) 行")
    }
    let original = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    let a = original.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    let b = cfg.renderedText().components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    if a == b {
        print("写回一致性：一致（\(a.count) 行）")
        exit(0)
    }
    print("写回一致性：不一致")
    for i in 0..<min(a.count, b.count) where a[i] != b[i] {
        print("DIFF[\(i)] 原=<\(a[i])>  回写=<\(b[i])>")
    }
    exit(2)
}

if CommandLine.arguments.contains("--ssh-selftest") {
    var fails = 0
    func check(_ ok: Bool, _ name: String, _ detail: String = "") {
        print((ok ? "PASS  " : "FAIL  ") + name + (detail.isEmpty ? "" : "  →  " + detail))
        if !ok { fails += 1 }
    }

    let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("ips_ssh_test_config")
    let backup = (NSTemporaryDirectory() as NSString).appendingPathComponent("ips_ssh_test_config.orig")
    let sample = """
    # 全局：keepalive
    Host *
        ServerAliveInterval 30

    # go42服务器
    Host go42
        HostName go42.wlgo.cc
        User root

    # 103服务器
    Host 103
        HostName 10.7.7.103
        User lindong
        Port 33798
        ProxyJump go42

    # 241服务器
    Host 241
        HostName 192.168.168.241
        User root
    """
    try? sample.write(toFile: tmp, atomically: true, encoding: .utf8)
    try? sample.write(toFile: backup, atomically: true, encoding: .utf8)

    let cfg = SSHConfig.shared
    cfg.overridePath = tmp
    cfg.load()

    let es = cfg.entries
    check(es.count == 3, "解析出 3 条具体 Host（Host * 归入原样保留块）", "实际 \(es.count)")
    if let e = es.first(where: { $0.aliases == "103" }) {
        check(e.hostName == "10.7.7.103", "103 HostName", e.hostName)
        check(e.user == "lindong", "103 User", e.user)
        check(e.port == "33798", "103 Port", e.port)
        check(e.extra.contains(where: { $0.contains("ProxyJump go42") }), "未识别指令保留在 extra")
    } else {
        check(false, "未找到 103")
    }

    // 原样写回：逐行比对（忽略行尾空白）
    let origLines = sample.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    let nowLines = cfg.renderedText().components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    if origLines != nowLines {
        for i in 0..<min(origLines.count, nowLines.count) where origLines[i] != nowLines[i] {
            print("DIFF[\(i)] orig=<\(origLines[i])> now=<\(nowLines[i])>")
        }
    }
    check(origLines == nowLines, "未编辑时写回内容与原文件一致", "原 \(origLines.count) 行 / 现 \(nowLines.count) 行")

    // 修改一条并保存
    if let e = es.first(where: { $0.aliases == "241" }) {
        e.user = "admin"
        e.hostName = "192.168.168.240"
        let r = cfg.save()
        check(r.ok, "保存到文件", r.message)
        let text = (try? String(contentsOfFile: tmp, encoding: .utf8)) ?? ""
        check(text.contains("HostName 192.168.168.240") && text.contains("User admin"), "改动已落盘")
        check(text.contains("ServerAliveInterval 30"), "全局块 Host * 未被破坏")
        check(text.contains("ProxyJump go42"), "其他指令未被删除")
        let attrs = (try? FileManager.default.attributesOfItem(atPath: tmp)) ?? [:]
        let perm = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        check(perm == 0o600, "文件权限 600", String(perm, radix: 8))
    }

    // ssh -G 解析（指向临时文件，不依赖真实配置）
    let v1 = cfg.verifyText(alias: "103")
    check(v1.contains("10.7.7.103") && v1.contains("33798"), "ssh -G 103 命中临时配置", v1.replacingOccurrences(of: "\n", with: " | "))
    let v2 = cfg.verifyText(alias: "241")
    check(v2.contains("192.168.168.240") && v2.contains("admin"), "ssh -G 241 读到最新改动", v2.replacingOccurrences(of: "\n", with: " | "))

    // 删除
    if let e = cfg.entries.first(where: { $0.aliases == "go42" }) {
        cfg.remove(e)
        let r = cfg.save()
        check(r.ok && !cfg.renderedText().contains("Host go42"), "删除 Host 块", r.message)
    }

    // ---- 密码保存 / askpass / 登录命令 ----
    let pwPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("ips_ssh_pw.json")
    try? FileManager.default.removeItem(atPath: pwPath)
    let store = SSHPasswordStore.makeForTest(path: pwPath)
    let tricky = "a b\"c$d'e\\f"
    store.set(tricky, for: "ips-pwtest")
    check(store.password(for: "IPS-PWTEST") == tricky, "密码存取（别名不区分大小写、含特殊字符）",
          store.password(for: "IPS-PWTEST") ?? "nil")
    let pwPerm = ((try? FileManager.default.attributesOfItem(atPath: pwPath))?[.posixPermissions] as? NSNumber)?.intValue ?? 0
    check(pwPerm == 0o600, "密码文件权限 600", String(pwPerm, radix: 8))
    let pwReload = SSHPasswordStore.makeForTest(path: pwPath)
    check(pwReload.password(for: "ips-pwtest") == tricky, "密码落盘后可重新读回")
    store.remove(alias: "ips-pwtest")
    check(store.password(for: "ips-pwtest") == nil, "删除别名时清掉密码")
    try? FileManager.default.removeItem(atPath: pwPath)

    let (cmd, auto) = SSHAskpass.launchCommand(alias: "ips-ask", password: "p@ss w\"x")
    check(auto && cmd.contains("SSH_ASKPASS_REQUIRE=force") && cmd.hasSuffix("ssh -o NumberOfPasswordPrompts=1 ips-ask"),
          "有密码时登录命令挂 askpass", cmd)
    if let sh = SSHAskpass.prepare(password: "p@ss w\"x") {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [sh]
        let pipe = Pipe()
        p.standardOutput = pipe
        try? p.run()
        p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        check(out.trimmingCharacters(in: .newlines) == "p@ss w\"x", "askpass 脚本原样回吐密码", out)
        let shPerm = ((try? FileManager.default.attributesOfItem(atPath: sh))?[.posixPermissions] as? NSNumber)?.intValue ?? 0
        check(shPerm == 0o700, "askpass 脚本 700", String(shPerm, radix: 8))
        let txtPerm = ((try? FileManager.default.attributesOfItem(atPath: SSHAskpass.dir().appendingPathComponent("pw.txt").path))?[.posixPermissions] as? NSNumber)?.intValue ?? 0
        check(txtPerm == 0o600, "askpass 密码文件 600", String(txtPerm, radix: 8))
    } else {
        check(false, "askpass 帮手生成")
    }
    try? FileManager.default.removeItem(at: SSHAskpass.dir())

    let (plain, auto2) = SSHAskpass.launchCommand(alias: "103", password: "  ")
    check(plain == "ssh 103" && !auto2, "没填密码时退化为普通 ssh", plain)

    // ---- config.d 文本解析 ----
    let cdSample = """
    Host web
        HostName 10.1.1.20
        User deploy

    Host db
        HostName 10.1.1.30
        Port 2222
    """
    let cdEntries = SSHConfig.parseEntries(cdSample)
    check(cdEntries.count == 2 && cdEntries[0].aliases == "web" && cdEntries[1].hostName == "10.1.1.30"
          && cdEntries[1].port == "2222", "config.d 文本可解析", "\(cdEntries.count) 条")

    print(fails == 0 ? "全部通过" : "失败 \(fails) 项")
    exit(fails == 0 ? 0 : 1)
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.run()
