import SwiftUI
import UIKit

struct ContentView: View {
    private enum Phase: Int {
        case idle = 0
        case kaslr = 1
        case exploit = 2
        case find = 3
        case remote = 4        // applying settings... (1/3)
        case done = 5
        case failed = 6
        case remote2 = 7       // applying settings... (2/3)
        case remote3 = 8       // applying settings... (3/3)
    }

    @AppStorage("animEnabled") private var enabled = true
    @AppStorage("animOpenSpeed") private var openSpeed = 0.70
    @AppStorage("animCloseSpeed") private var closeSpeed = 0.70
    @AppStorage("animSyncHome") private var syncHome = true
    @AppStorage("diagStopAfterKRW") private var diagStopAfterKRW = false
    @State private var phase: Phase = .idle
    @State private var autoRunsRemaining = 0
    @State private var supported = FluidityIsSupportedDevice()
    @State private var showLog = false
    @State private var logExists = false

    private var logFileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Fluidity.log")
    }

    private var isRunning: Bool {
        phase != .idle && phase != .done && phase != .failed
    }

    private var progressTitle: String {
        switch phase {
        case .kaslr:
            return "绕过 KASLR…"
        case .exploit:
            return "执行内核利用…"
        case .find:
            return "查找 SpringBoard…"
        case .remote, .remote2:
            return "应用中…"
        case .remote3:
            return "收尾…"
        default:
            return ""
        }
    }

    private var actionButtonTitle: String {
        if isRunning { return progressTitle }
        if phase == .failed { return "重试" }
        if phase == .done { return "再次应用" }
        return "应用到 SpringBoard"
    }

    private var statusText: String {
        switch phase {
        case .idle:
            return "就绪。"
        case .failed:
            return "失败 —— 重试无效请重启设备。"
        case .done:
            return "已应用。可修改数值后再次应用，无需重启。"
        default:
            return progressTitle
        }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [.cyan, .blue],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Image(systemName: "drop.fill")
                            .font(.system(size: 25, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 52, height: 52)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fluidity")
                            .font(.title2.weight(.bold))
                        Text("实时调整 SpringBoard 动画速度")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }

            if !supported {
                Section {
                    Label("不支持的设备或系统版本", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Fluidity 支持 iPhone19,4 / 24A94425、iPhone19,2 / 24A446、iPhone19,3 / 24A446、iPhone18,1 / 24B156 和 iPhone17,2 / 24A446。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("兼容性")
                }
            }

            Section {
                Toggle("启用", isOn: $enabled)
                    .disabled(isRunning)

                speedSlider(title: "打开动画速度", value: $openSpeed)

                speedSlider(title: "关闭动画速度", value: $closeSpeed)

                Toggle("同步主屏幕与壁纸", isOn: $syncHome)
                    .disabled(isRunning || !enabled)
            } header: {
                Text("App 动画速度")
            } footer: {
                Text("1.00 = 原始值。数值越小，App 打开/关闭动画越慢越顺滑；越大越快。数值自动保存。")
            }

            Section {
                Button(action: runAnimationSpeed) {
                    HStack(spacing: 8) {
                        if isRunning {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(actionButtonTitle)
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isRunning || !supported)
            } footer: {
                Text("通过 RemoteCall 实时应用到 SpringBoard，无需注销。可多次应用；若之后失败，请重启后再试。")
            }

            if phase != .idle {
                Section("状态") {
                    HStack(spacing: 8) {
                        if phase == .failed {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.red)
                        } else if phase == .done {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(statusText)
                            .foregroundStyle(phase == .failed ? .red : .primary)
                    }
                }
            }

            Section {
                Button {
                    logExists = FileManager.default.fileExists(atPath: logFileURL.path)
                    showLog = true
                } label: {
                    Label("查看日志", systemImage: "doc.text.magnifyingglass")
                }
                if logExists {
                    ShareLink(item: logFileURL) {
                        Label("导出日志", systemImage: "square.and.arrow.up")
                    }
                }
            } header: {
                Text("日志")
            } footer: {
                Text("每写一行都会刷盘到 Documents/Fluidity.log。应用失败或重启后可直接导出，日志跨重启保留。")
            }

            Section {
                Toggle("诊断：内核读写完成后停止", isOn: $diagStopAfterKRW)
                    .disabled(isRunning)
            } header: {
                Text("诊断")
            } footer: {
                Text("仅用于测试：完成 KASLR + 内核读写后停止，不进入 RemoteCall。日志逐行写入 Documents/Fluidity.log，panic 也不会丢。")
            }
        }
        .navigationTitle("Fluidity")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            supported = FluidityIsSupportedDevice()
            logExists = FileManager.default.fileExists(atPath: logFileURL.path)
            applyArgumentOverrides()
            if CommandLine.arguments.contains("--auto-run") {
                // Give the first frame a moment to render before starting.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    runAnimationSpeed()
                }
            }
        }
        .sheet(isPresented: $showLog) {
            LogView()
        }
    }

    private func speedSlider(title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.2fx", value.wrappedValue))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: 0.25...2.0, step: 0.05)
                .disabled(isRunning || !enabled)
        }
    }

    private func applyArgumentOverrides() {
        let arguments = CommandLine.arguments
        func value(after prefix: String) -> String? {
            for argument in arguments where argument.hasPrefix(prefix) {
                return String(argument.dropFirst(prefix.count))
            }
            return nil
        }
        if let text = value(after: "--anim-enabled=") {
            enabled = (text as NSString).boolValue
        }
        if let text = value(after: "--anim-open="), let parsed = Double(text) {
            openSpeed = min(max(parsed, 0.15), 3.0)
        }
        if let text = value(after: "--anim-close="), let parsed = Double(text) {
            closeSpeed = min(max(parsed, 0.15), 3.0)
        }
        if let text = value(after: "--anim-sync=") {
            syncHome = (text as NSString).boolValue
        }
        if let text = value(after: "--anim-runs="), let parsed = Int(text), parsed > 0 {
            autoRunsRemaining = parsed - 1
        }
    }

    private func finishPhase(_ newPhase: FluidityPhase) {
        guard let mapped = Phase(rawValue: Int(newPhase.rawValue)) else { return }
        phase = mapped
        if mapped == .failed {
            UIApplication.shared.isIdleTimerDisabled = false
        } else if mapped == .done {
            UIApplication.shared.isIdleTimerDisabled = false
            if autoRunsRemaining > 0 {
                autoRunsRemaining -= 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    runAnimationSpeed()
                }
            }
        }
    }

    private func runAnimationSpeed() {
        guard !isRunning, supported else { return }
        phase = .kaslr
        showLog = false
        UIApplication.shared.isIdleTimerDisabled = true
        FluidityApplyAnimationSpeed(enabled, openSpeed, closeSpeed, syncHome) { newPhase in
            DispatchQueue.main.async {
                finishPhase(newPhase)
            }
        }
    }
}

private struct LogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var logText = ""

    var body: some View {
        NavigationStack {
            Group {
                if logText.isEmpty {
                    ContentUnavailableView(
                        "暂无日志",
                        systemImage: "doc.text",
                        description: Text("运行一次应用后才会生成日志。")
                    )
                } else {
                    ScrollView {
                        Text(logText)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                }
            }
            .navigationTitle("Fluidity 日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: logFileURL) {
                        Label("导出", systemImage: "square.and.arrow.up")
                    }
                    .disabled(logText.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
            .onAppear(perform: loadLog)
        }
    }

    private var logFileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Fluidity.log")
    }

    private func loadLog() {
        logText = (try? String(contentsOf: logFileURL, encoding: .utf8)) ?? ""
    }
}
