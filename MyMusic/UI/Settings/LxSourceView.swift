import SwiftUI
import Foundation
import UIKit
import UniformTypeIdentifiers

/// 洛雪音源配置页。
/// 上半部分是真正的 JS 自定义音源：iOS 自带 JavaScriptCore，直接执行洛雪
/// 生态的 `.js` 脚本（与 Coda 同一套宿主 API），取流优先走它。
/// 下半部分是 HTTP 解析端点，作为没有脚本或脚本全部失败时的兜底。
struct LxSourceView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme

    @State private var scripts: [LxScript] = LxScriptStore.shared.scripts
    @State private var jsScripts: [LXJSScript] = LXJSSourceStore.shared.scripts
    @State private var newName = ""
    @State private var newURL = ""
    @State private var jsURL = ""
    @State private var jsBusy = false
    @State private var showImporter = false
    @State private var testing: [String: String] = [:]
    @State private var jsTesting: [String: String] = [:]
    @State private var editMode: EditMode = .inactive

    var body: some View {
        List {
            Section {
                if jsScripts.isEmpty {
                    Text("还没有导入 JS 音源。可在下方粘贴脚本链接，或从文件选择 `.js`。")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                }
                ForEach(jsScripts) { script in
                    jsRow(script)
                }
            } header: {
                Text("洛雪 JS 音源（\(jsScripts.filter(\.enabled).count)/\(jsScripts.count) 启用）")
            } footer: {
                Text("iOS 系统自带 JavaScriptCore，可直接运行洛雪生态的 `.js` 自定义音源，无需 QuickJS。脚本按顺序尝试：先本平台，再网易云 / QQ / 酷狗 / 酷我 / 咪咕；音质按 128k → 320k → flac → flac24bit 逐级降。")
            }

            Section {
                TextField("https://example.com/source.js", text: $jsURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button {
                    Task { await importRemote() }
                } label: {
                    Label(jsBusy ? "导入中…" : "从链接导入", systemImage: "arrow.down.circle")
                }
                .disabled(jsBusy || jsURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button {
                    importFromPasteboard()
                } label: {
                    Label("粘贴脚本内容", systemImage: "doc.on.clipboard")
                }
                Button {
                    showImporter = true
                } label: {
                    Label("选择 .js 文件", systemImage: "folder")
                }
            } header: {
                Text("导入 JS 脚本")
            } footer: {
                Text("支持洛雪音源脚本（`lx.musicUrl` / `lx.request` 等接口）；同名脚本会被覆盖。部分脚本需要在其设置里填写 cookie，本页只负责运行。")
            }

            Section {
                ForEach(scripts) { script in
                    row(script)
                }
                .onMove { offsets, destination in
                    LxScriptStore.shared.move(from: offsets, to: destination)
                    reload()
                }
                .onDelete { offsets in
                    offsets.map { scripts[$0].id }.forEach(LxScriptStore.shared.remove)
                    reload()
                }
            } header: {
                Text("HTTP 解析源（兜底，\(scripts.filter(\.enabled).count)/\(scripts.count) 启用）")
            } footer: {
                Text("JS 脚本没有配置或全部取流失败时，才走这些解析端点。顺序即尝试顺序。")
            }

            Section {
                TextField("名称，例如「自建解析」", text: $newName)
                TextField("https://example.com/music", text: $newURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button {
                    if let text = UIPasteboard.general.string,
                       !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        newURL = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    } else {
                        model.showToast("剪贴板里没有地址")
                    }
                } label: {
                    Label("从剪贴板粘贴地址", systemImage: "doc.on.clipboard")
                }
                Button {
                    guard let item = LxScriptStore.shared.add(name: newName, baseURL: newURL) else {
                        model.showToast("解析源地址无效")
                        return
                    }
                    model.showToast("已添加 \(item.name)")
                    newName = ""
                    newURL = ""
                    reload()
                } label: {
                    Label("添加解析源", systemImage: "plus.circle.fill")
                }
                .disabled(newURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
                Text("添加解析端点")
            } footer: {
                Text("兼容洛雪解析端点协议：粘贴基础地址或完整的 `.../wy_song_kw.php`、`.../kg_song_kw.php` 都会自动归一化。")
            }

            Section {
                Button {
                    Task { await testAll() }
                } label: {
                    Label("自检全部音源", systemImage: "waveform.path.ecg")
                }
                Button("恢复默认海棠端点") {
                    LxScriptStore.shared.resetToDefaults()
                    reload()
                }
            } header: {
                Text("自检")
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, $editMode)
        .navigationTitle("洛雪音源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .onAppear(perform: reload)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: jsContentTypes) { result in
            handleFile(result)
        }
    }

    // MARK: - JS 音源

    private var jsContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .data]
        if let js = UTType(filenameExtension: "js") { types.insert(js, at: 0) }
        return types
    }

    private func jsRow(_ script: LXJSScript) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(script.name).font(.system(size: 15, weight: .semibold))
                    Text(jsDetail(script))
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { script.enabled },
                    set: { value in
                        LXJSSourceStore.shared.setEnabled(script.id, value)
                        reload()
                    }
                ))
                .labelsHidden()
            }
            HStack(spacing: 12) {
                Button("测试") {
                    jsTesting[script.id] = "加载中…"
                    Task {
                        let text = await LXJSSourceStore.shared.test(script.id)
                        jsTesting[script.id] = text
                        reload()
                    }
                }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.borderless)
                Button("删除", role: .destructive) {
                    LXJSSourceStore.shared.remove(script.id)
                    reload()
                }
                .font(.system(size: 11))
                .buttonStyle(.borderless)
                if let result = jsTesting[script.id] ?? LXJSSourceStore.shared.statuses[script.id] {
                    Text(result)
                        .font(.system(size: 11))
                        .foregroundStyle(result.hasPrefix("可用") ? theme.palette.primary
                                         : theme.palette.onSurfaceVariant)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func jsDetail(_ script: LXJSScript) -> String {
        var bits: [String] = []
        if !script.version.isEmpty { bits.append("v\(script.version)") }
        if !script.author.isEmpty { bits.append(script.author) }
        if let caps = script.capabilities, !caps.isEmpty {
            bits.append(caps.keys.sorted().joined(separator: "/"))
        }
        if let url = script.sourceURL, !url.isEmpty { bits.append(url) }
        return bits.isEmpty ? "未加载" : bits.joined(separator: " · ")
    }

    private func importRemote() async {
        jsBusy = true
        defer { jsBusy = false }
        do {
            let item = try await LXJSSourceStore.shared.add(remote: jsURL)
            model.showToast("已导入「\(item.name)」")
            jsURL = ""
            reload()
        } catch {
            model.showToast(error.localizedDescription)
        }
    }

    private func importFromPasteboard() {
        guard let text = UIPasteboard.general.string,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            model.showToast("剪贴板里没有脚本")
            return
        }
        do {
            let item = try LXJSSourceStore.shared.add(script: text, name: "")
            model.showToast("已导入「\(item.name)」")
            reload()
        } catch {
            model.showToast(error.localizedDescription)
        }
    }

    private func handleFile(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                model.showToast("无法读取脚本编码")
                return
            }
            let item = try LXJSSourceStore.shared.add(script: text,
                                                      name: url.deletingPathExtension().lastPathComponent)
            model.showToast("已导入「\(item.name)」")
            reload()
        } catch {
            model.showToast(error.localizedDescription)
        }
    }

    // MARK: - HTTP 端点

    private func row(_ script: LxScript) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(script.name).font(.system(size: 15, weight: .semibold))
                    Text(script.baseURL)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { script.enabled },
                    set: { value in
                        LxScriptStore.shared.setEnabled(script.id, value)
                        reload()
                    }
                ))
                .labelsHidden()
            }
            if !script.note.isEmpty {
                Text(script.note)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.palette.onSurfaceVariant)
            }
            HStack(spacing: 10) {
                Button("测试") {
                    Task { await test(script) }
                }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.borderless)
                if let result = testing[script.id] {
                    Text(result)
                        .font(.system(size: 11))
                        .foregroundStyle(result.hasPrefix("可用") ? theme.palette.primary
                                         : theme.palette.onSurfaceVariant)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func reload() {
        scripts = LxScriptStore.shared.scripts
        jsScripts = LXJSSourceStore.shared.scripts
    }

    private func testAll() async {
        for script in jsScripts {
            let text = await LXJSSourceStore.shared.test(script.id)
            jsTesting[script.id] = text
        }
        for script in scripts { await test(script) }
    }

    private func test(_ script: LxScript) async {
        var components = URLComponents(string: script.baseURL + "/wy_song_kw.php")
        components?.queryItems = [
            URLQueryItem(name: "type", value: "json"),
            URLQueryItem(name: "id", value: "186016"),
            URLQueryItem(name: "level", value: "standard")
        ]
        guard let url = components?.url else {
            testing[script.id] = "地址无效"
            return
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                testing[script.id] = "HTTP 异常"
                return
            }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let code = (json?["code"] as? NSNumber)?.intValue ?? -1
            let address = ((json?["data"] as? [String: Any])?["url"] as? String) ?? ""
            testing[script.id] = code == 200 && !address.isEmpty ? "可用" : "返回 code=\(code)"
        } catch {
            testing[script.id] = "连接失败"
        }
    }
}
