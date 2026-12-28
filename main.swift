import Cocoa
import Network
import ServiceManagement

struct IPResult {
    let ip: String
    let countryName: String
    let countryCode: String
    let source: String
}

private enum ProbeSource: CaseIterable {
    case cloudflare
    case ipInfo
    case ipSb
    case countryIs
    case freeIpApi

    var label: String {
        switch self {
        case .cloudflare: return "Cloudflare"
        case .ipInfo: return "ipinfo.io"
        case .ipSb: return "ip.sb"
        case .countryIs: return "country.is"
        case .freeIpApi: return "freeipapi"
        }
    }

    var urlString: String {
        switch self {
        case .cloudflare: return "https://www.cloudflare.com/cdn-cgi/trace"
        case .ipInfo: return "https://ipinfo.io/json"
        case .ipSb: return "https://api.ip.sb/geoip"
        case .countryIs: return "https://api.country.is/"
        case .freeIpApi: return "https://free.freeipapi.com/api/v1/json"
        }
    }

    var priority: Int {
        switch self {
        case .cloudflare: return 0
        case .ipInfo: return 1
        case .ipSb: return 2
        case .countryIs: return 3
        case .freeIpApi: return 4
        }
    }
}

private enum IPFilter {
    private static let invalidCountryCodes: Set<String> = ["XX", "ZZ", "T1"]

    static func isValidCountryCode(_ code: String) -> Bool {
        let upper = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard upper.count == 2 else { return false }
        guard !invalidCountryCodes.contains(upper) else { return false }
        return upper.unicodeScalars.allSatisfy { $0.value >= 65 && $0.value <= 90 }
    }

    static func isLocalOrPrivateIP(_ rawIP: String) -> Bool {
        let ip = rawIP.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ip.isEmpty || ip == "localhost" { return true }

        // IPv4 checks
        let parts = ip.split(separator: ".")
        if parts.count == 4 {
            let nums = parts.compactMap { Int($0) }
            if nums.count == 4 && nums.allSatisfy({ (0...255).contains($0) }) {
                let a = nums[0], b = nums[1]
                if a == 0 || a == 10 || a == 127 { return true }
                if a == 169 && b == 254 { return true }
                if a == 172 && (16...31).contains(b) { return true }
                if a == 192 && b == 168 { return true }
                if a == 100 && (64...127).contains(b) { return true }
                if a >= 224 { return true }
                return false
            }
        }

        // IPv6 checks
        if ip.contains(":") {
            if ip == "::1" || ip == "::" { return true }
            if ip.hasPrefix("fc") || ip.hasPrefix("fd") || ip.hasPrefix("fe8") ||
                ip.hasPrefix("fe9") || ip.hasPrefix("fea") || ip.hasPrefix("feb") ||
                ip.hasPrefix("ff") {
                return true
            }
            if ip.hasPrefix("::ffff:") {
                let mapped = String(ip.dropFirst("::ffff:".count))
                return isLocalOrPrivateIP(mapped)
            }
        }

        return false
    }

    static func localizedCountryName(code: String, fallback: String = "") -> String {
        let trimmedFallback = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedFallback.isEmpty { return trimmedFallback }
        return Locale(identifier: "en_US").localizedString(forRegionCode: code) ?? code
    }

    static func parseResponse(source: ProbeSource, data: Data) -> IPResult? {
        var ip = ""
        var code = ""
        var name = ""

        switch source {
        case .cloudflare:
            guard let text = String(data: data, encoding: .utf8) else { return nil }
            for line in text.split(whereSeparator: \.isNewline) {
                if line.hasPrefix("ip=") {
                    ip = String(line.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                } else if line.hasPrefix("loc=") {
                    code = String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                }
            }
        case .ipInfo:
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            ip = (json["ip"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            code = (json["country"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        case .ipSb:
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            ip = (json["ip"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            code = (json["country_code"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            name = (json["country"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        case .countryIs:
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            ip = (json["ip"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            code = (json["country"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        case .freeIpApi:
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            ip = (json["ipAddress"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            code = (json["countryCode"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            name = (json["countryName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard !isLocalOrPrivateIP(ip), isValidCountryCode(code) else { return nil }
        return IPResult(
            ip: ip,
            countryName: localizedCountryName(code: code, fallback: name),
            countryCode: code,
            source: source.label
        )
    }

    static func pickBest(candidates: [(ProbeSource, IPResult)], ignoreDirectCN: Bool) -> (result: IPResult, isDirectFallback: Bool)? {
        let sorted = candidates.sorted { $0.0.priority < $1.0.priority }.map { $0.1 }
        guard !sorted.isEmpty else { return nil }
        if ignoreDirectCN {
            if let proxyResult = sorted.first(where: { $0.countryCode != "CN" }) {
                return (proxyResult, false)
            }
            return (sorted[0], true)
        }
        return (sorted[0], false)
    }
}

class IPMenuController: NSObject {
    private static let prefIgnoreDirectCN = "ignoreDirectCN"

    let statusItem: NSStatusItem
    private let infoMenuItem = NSMenuItem(title: "正在获取代理出口...", action: nil, keyEquivalent: "")
    private let sourceMenuItem = NSMenuItem(title: "来源: 等待检测", action: nil, keyEquivalent: "")
    private let updateTimeMenuItem = NSMenuItem(title: "上次更新: 尚未更新", action: nil, keyEquivalent: "")
    private let copyIPMenuItem = NSMenuItem(title: "复制 IP", action: nil, keyEquivalent: "c")
    private let ignoreCNMenuItem = NSMenuItem(title: "屏蔽国内直连（优先代理出口）", action: nil, keyEquivalent: "")
    private let launchAtLoginMenuItem = NSMenuItem(title: "开机自启动", action: nil, keyEquivalent: "")
    private let versionMenuItem = NSMenuItem(title: "版本 v1.1.0", action: nil, keyEquivalent: "")

    private var currentIP = ""
    private var fetchGeneration = 0
    private var timer: Timer?
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.ipcountry.networkmonitor")
    private var debounceWorkItem: DispatchWorkItem?
    private var hasReceivedInitialPath = false

    private var ignoreDirectCN: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.prefIgnoreDirectCN) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Self.prefIgnoreDirectCN)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.prefIgnoreDirectCN)
        }
    }

    private let appVersion: String = {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return short?.isEmpty == false ? short! : "1.1.0"
    }()

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.title = "IP"
        }

        setupMenu()
        fetchIP()
        startTimer()
        startNetworkMonitoring()
    }

    private func setupMenu() {
        let menu = NSMenu()

        infoMenuItem.isEnabled = false
        menu.addItem(infoMenuItem)

        sourceMenuItem.isEnabled = false
        menu.addItem(sourceMenuItem)

        updateTimeMenuItem.isEnabled = false
        menu.addItem(updateTimeMenuItem)

        copyIPMenuItem.action = #selector(copyIP)
        copyIPMenuItem.target = self
        copyIPMenuItem.isEnabled = false
        menu.addItem(copyIPMenuItem)

        menu.addItem(NSMenuItem.separator())

        ignoreCNMenuItem.action = #selector(toggleIgnoreDirectCN)
        ignoreCNMenuItem.target = self
        ignoreCNMenuItem.state = ignoreDirectCN ? .on : .off
        menu.addItem(ignoreCNMenuItem)

        launchAtLoginMenuItem.action = #selector(toggleLaunchAtLogin)
        launchAtLoginMenuItem.target = self
        launchAtLoginMenuItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(launchAtLoginMenuItem)

        let refreshItem = NSMenuItem(title: "立即刷新", action: #selector(manualRefresh), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        menu.addItem(NSMenuItem.separator())

        versionMenuItem.title = "版本 v\(appVersion)"
        versionMenuItem.isEnabled = false
        menu.addItem(versionMenuItem)

        let quitItem = NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.fetchIP()
        }
    }

    private func startNetworkMonitoring() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if !self.hasReceivedInitialPath {
                    self.hasReceivedInitialPath = true
                    return
                }
                guard path.status == .satisfied else {
                    self.statusItem.button?.title = "OFF"
                    self.infoMenuItem.title = "当前无网络连接"
                    self.sourceMenuItem.title = "来源: 离线"
                    return
                }
                self.debounceWorkItem?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    self?.fetchIP()
                }
                self.debounceWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    @objc private func manualRefresh() {
        fetchIP()
    }

    @objc private func toggleIgnoreDirectCN() {
        let next = !ignoreDirectCN
        ignoreDirectCN = next
        ignoreCNMenuItem.state = next ? .on : .off
        fetchIP()
    }

    private func fetchIP() {
        fetchGeneration += 1
        let activeGeneration = fetchGeneration
        let filterCN = ignoreDirectCN

        statusItem.button?.title = "IP..."

        let group = DispatchGroup()
        let resultsLock = NSLock()
        var candidates: [(ProbeSource, IPResult)] = []

        for source in ProbeSource.allCases {
            guard let url = URL(string: source.urlString) else { continue }
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 5

            group.enter()
            URLSession.shared.dataTask(with: request) { data, response, _ in
                defer { group.leave() }
                guard let httpResp = response as? HTTPURLResponse,
                      httpResp.statusCode == 200,
                      let data = data,
                      let parsed = IPFilter.parseResponse(source: source, data: data) else {
                    return
                }
                resultsLock.lock()
                candidates.append((source, parsed))
                resultsLock.unlock()
            }.resume()
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self, activeGeneration == self.fetchGeneration else { return }

            guard let selection = IPFilter.pickBest(candidates: candidates, ignoreDirectCN: filterCN) else {
                self.statusItem.button?.title = "ERR"
                self.infoMenuItem.title = "获取失败: 所有检测源不可用"
                self.sourceMenuItem.title = "来源: 无可用结果"
                return
            }

            let info = selection.result
            let flag = self.countryFlag(from: info.countryCode)
            self.currentIP = info.ip

            if selection.isDirectFallback {
                self.statusItem.button?.title = "\(info.countryCode)·直"
                self.infoMenuItem.title = "\(flag) \(info.countryName) (\(info.countryCode)) - 仅检测到国内直连"
                self.sourceMenuItem.title = "来源: \(info.source)（已屏蔽检查 \(candidates.count) 个源，未见海外代理）"
            } else {
                self.statusItem.button?.title = info.countryCode
                self.infoMenuItem.title = "\(flag) \(info.countryName) (\(info.countryCode))"
                let filteredCount = candidates.filter { $0.1.countryCode == "CN" }.count
                if filterCN && filteredCount > 0 {
                    self.sourceMenuItem.title = "来源: \(info.source)（已忽略 \(filteredCount) 个国内直连）"
                } else {
                    self.sourceMenuItem.title = "来源: \(info.source)"
                }
            }

            self.copyIPMenuItem.title = "复制 IP: \(info.ip)"
            self.copyIPMenuItem.isEnabled = true

            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm:ss"
            self.updateTimeMenuItem.title = "上次更新: \(formatter.string(from: Date()))"
        }
    }

    @objc private func copyIP() {
        guard !currentIP.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(currentIP, forType: .string)

        copyIPMenuItem.title = "已复制: \(currentIP)"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self else { return }
            self.copyIPMenuItem.title = "复制 IP: \(self.currentIP)"
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let shouldEnable = (launchAtLoginMenuItem.state == .off)
        do {
            if shouldEnable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            infoMenuItem.title = "自启动设置失败: \(error.localizedDescription)"
        }
        launchAtLoginMenuItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func countryFlag(from code: String) -> String {
        guard code.count == 2 else { return "" }
        let base: UInt32 = 127397
        return code.uppercased().unicodeScalars.compactMap {
            UnicodeScalar(base + $0.value).map(String.init)
        }.joined()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = IPMenuController()
app.run()
