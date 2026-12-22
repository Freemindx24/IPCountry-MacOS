import Cocoa
import Network
import ServiceManagement

struct IPInfo: Decodable {
    let ipAddress: String
    let countryName: String
    let countryCode: String
}

class IPMenuController: NSObject {
    let statusItem: NSStatusItem
    private let infoMenuItem = NSMenuItem(title: "正在获取 IP 信息...", action: nil, keyEquivalent: "")
    private let updateTimeMenuItem = NSMenuItem(title: "上次更新: 尚未更新", action: nil, keyEquivalent: "")
    private let copyIPMenuItem = NSMenuItem(title: "复制 IP", action: nil, keyEquivalent: "c")
    private let launchAtLoginMenuItem = NSMenuItem(title: "开机自启动", action: nil, keyEquivalent: "")

    private var currentIP = ""
    private var timer: Timer?
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.ipcountry.networkmonitor")
    private var debounceWorkItem: DispatchWorkItem?
    private var hasReceivedInitialPath = false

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

        updateTimeMenuItem.isEnabled = false
        menu.addItem(updateTimeMenuItem)

        copyIPMenuItem.action = #selector(copyIP)
        copyIPMenuItem.target = self
        copyIPMenuItem.isEnabled = false
        menu.addItem(copyIPMenuItem)

        menu.addItem(NSMenuItem.separator())

        launchAtLoginMenuItem.action = #selector(toggleLaunchAtLogin)
        launchAtLoginMenuItem.target = self
        launchAtLoginMenuItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(launchAtLoginMenuItem)

        let refreshItem = NSMenuItem(title: "立即刷新", action: #selector(manualRefresh), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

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

    private func fetchIP() {
        guard let url = URL(string: "https://free.freeipapi.com/api/v1/json") else { return }
        statusItem.button?.title = "IP..."

        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 8

        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let error = error {
                    self.statusItem.button?.title = "ERR"
                    self.infoMenuItem.title = "获取失败: \(error.localizedDescription)"
                    return
                }
                guard let data = data,
                      let info = try? JSONDecoder().decode(IPInfo.self, from: data) else {
                    self.statusItem.button?.title = "ERR"
                    self.infoMenuItem.title = "数据解析失败"
                    return
                }

                let code = info.countryCode.uppercased()
                let flag = self.countryFlag(from: code)
                self.currentIP = info.ipAddress

                self.statusItem.button?.title = code
                self.infoMenuItem.title = "\(flag) \(info.countryName) (\(code))"
                self.copyIPMenuItem.title = "复制 IP: \(info.ipAddress)"
                self.copyIPMenuItem.isEnabled = true

                let formatter = DateFormatter()
                formatter.dateFormat = "HH:mm:ss"
                self.updateTimeMenuItem.title = "上次更新: \(formatter.string(from: Date()))"
            }
        }.resume()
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
