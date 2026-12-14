import AppKit
import SwiftUI

struct PanelView: View {
    @ObservedObject var store: StatusStore
    @State private var tab = Tab.overview
    @State private var selectedDiagnostic: String?

    private enum Tab: String, CaseIterable {
        case overview = "总览"
        case watchdog = "看门狗"
        case privacy = "泄露自查"
        case incidents = "事故诊断"
        case settings = "设置"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("面板", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
            Divider()

            if tab == .incidents, let selectedDiagnostic {
                DiagnosticView(store: store, name: selectedDiagnostic) {
                    self.selectedDiagnostic = nil
                }
                .id(selectedDiagnostic)
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let message = store.errorMessage, tab != .settings {
                            Label(message, systemImage: "exclamationmark.circle")
                                .font(.subheadline)
                                .foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        content
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(tab)
            }

            Divider()
            HStack {
                Text(store.snapshot.map { "状态更新于 \($0.generatedAt)" } ?? "127.0.0.1:\(store.port)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("退出 ClashGuard") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.link)
                    .font(.caption)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .frame(width: 480, height: 600)
    }

    private var header: some View {
        HStack {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(store.health.color)
                .accessibilityHidden(true)
            Text("ClashGuard").font(.title3.weight(.semibold))
            Spacer()
            if store.refreshing {
                ProgressView().controlSize(.small).accessibilityLabel("正在刷新")
            }
            Button {
                store.refresh(force: true)
            } label: {
                Label("立即刷新", systemImage: "arrow.clockwise")
            }
            .disabled(store.refreshing)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    @ViewBuilder private var content: some View {
        if tab == .settings {
            SettingsView(store: store)
        } else if let status = store.snapshot {
            switch tab {
            case .overview:
                overview(status)
            case .watchdog:
                if status.localFilesEnabled == false {
                    Card(title: "看门狗") { Text("未启用本地日志读取").foregroundStyle(.secondary) }
                } else {
                    watchdog(status.watchdog)
                }
            case .privacy:
                privacy(status.system)
            case .incidents:
                incidents(status.diagFiles, enabled: status.localFilesEnabled != false)
            case .settings:
                EmptyView()
            }
        } else {
            Text(store.refreshing ? "正在读取本地状态…" : "暂无状态")
                .foregroundStyle(.secondary)
        }
    }

    private func overview(_ status: StatusSnapshot) -> some View {
        let exit = status.exit
        let clash = status.clash
        let comparison = exit.ip.flatMap(store.matchesExpected).map { $0 ? "一致" : "不一致" }
        return VStack(spacing: 12) {
            Card(title: "出口检测") {
                HStack(alignment: .firstTextBaseline) {
                    Text(exit.ip ?? "无响应")
                        .font(.system(size: 28, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                    Spacer()
                    Text(store.health.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(store.health.color)
                }
                field("期望 IP", store.comparisonIP ?? "未设置")
                field("是否一致", comparison ?? (exit.ok ? "未比较" : "探测失败"))
                field("ISP / 机构", exit.org)
                field("地点", [exit.city, exit.region, exit.country].compactMap { $0 }.joined(separator: " · "))
                field("时区", exit.timezone)
                field("探测时间", exit.checkedAt)
                if let error = exit.error { field("错误", error) }
            }
            Card(title: "链路状态") {
                if let error = clash.error { field("内核", error) }
                field("模式", clash.mode)
                field("TUN", clash.tunEnabled.map { $0 ? "开" : "关" })
                field("GLOBAL 选择", clash.globalNow)
                field("前置组当前节点", clash.frontGroupNow)
                field("前置节点延迟", clash.frontDelayMs.map { "\($0) ms" })
                field("住宅出口选择", clash.residentialNow)
                field("住宅出口延迟", clash.residentialDelayMs.map { "\($0) ms" })
            }
        }
    }

    private func watchdog(_ watchdog: StatusSnapshot.Watchdog) -> some View {
        VStack(spacing: 12) {
            Card(title: "看门狗") {
                field("当前连续失败次数", watchdog.currentFailStreak.map(String.init))
                field("24 小时异常探测次数", String(watchdog.wrongProbes24H))
                field("24 小时恢复次数", String(watchdog.recoveries24H))
                field("最近恢复时间", watchdog.lastRecoveryAt)
                field("看门狗最近探测", watchdog.lastProbeAt)
            }
            Card(title: "最近 12 行日志") {
                ScrollView {
                    Text(watchdog.logTail.isEmpty ? "暂无日志" : watchdog.logTail.suffix(12).joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, 6)
                }
                .frame(height: 190)
            }
        }
    }

    private func privacy(_ system: StatusSnapshot.SystemChecks) -> some View {
        Card(title: "泄露自查") {
            field("到 1.1.1.1 的路由接口", system.routeInterfaceFor1111)
            field("是否走 TUN", system.routeInterfaceFor1111.map { _ in system.routeViaTun ? "是" : "否" })
            field("系统 DNS", system.systemDnsServers.joined(separator: ", "))
            field("en0 全局 IPv6", system.ipv6GlobalPresent ? system.en0GlobalIpv6.joined(separator: ", ") : "无")
            Text("PF 规则需要管理员权限读取，本 App 未检测 PF 状态。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            Button("打开 BrowserLeaks 检测 WebRTC") {
                NSWorkspace.shared.open(URL(string: "https://browserleaks.com/ip")!)
            }
        }
    }

    private func incidents(_ names: [String], enabled: Bool) -> some View {
        Card(title: "事故诊断记录") {
            if names.isEmpty {
                Text(enabled ? "暂无诊断记录" : "未启用本地诊断读取").foregroundStyle(.secondary)
            } else {
                ForEach(names, id: \.self) { name in
                    Button {
                        selectedDiagnostic = name
                    } label: {
                        HStack {
                            Image(systemName: "doc.text")
                            Text(name).font(.system(.caption, design: .monospaced))
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption2)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 5)
                }
            }
        }
    }

    private func field(_ label: String, _ value: String?) -> some View {
        LabeledContent(label) {
            Text(value.flatMap { $0.isEmpty ? nil : $0 } ?? "—")
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.callout)
    }
}

private struct Card<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct DiagnosticView: View {
    let store: StatusStore
    let name: String
    let close: () -> Void
    @State private var content: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button(action: close) { Label("返回", systemImage: "chevron.left") }
                Text(name).font(.headline).textSelection(.enabled)
            }
            if let content {
                ScrollView {
                    Text(content.isEmpty ? "（空文件）" : content)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let errorMessage {
                Text(errorMessage).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            do {
                content = try await store.diagnostic(name)
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var store: StatusStore
    @State private var ip = ""
    @State private var port = ""
    @State private var errorMessage: String?

    var body: some View {
        Card(title: "设置") {
            LabeledContent("期望出口 IP") {
                TextField("留空时使用服务设置", text: $ip)
                    .labelsHidden()
                    .frame(width: 215)
            }
            LabeledContent("服务端口") {
                TextField("服务端口", text: $port)
                    .labelsHidden()
                    .frame(width: 215)
            }
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button("保存") {
                    do {
                        try store.save(expectedIP: ip, port: port)
                        ip = store.expectedIP
                        port = String(store.port)
                        errorMessage = nil
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(ip == store.expectedIP && port == String(store.port))
                if let apiIP = store.snapshot?.expectedIp, !store.expectedIP.isEmpty, apiIP != store.expectedIP {
                    Text("已有服务的期望 IP 为 \(apiIP)，本面板按上述设置比较。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            ip = store.expectedIP
            port = String(store.port)
        }
    }
}
