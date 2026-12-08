import SwiftUI
import Foundation

/// 洛雪音源配置页。和 Coda 的 `LXMusicUnblockSource` 一样，用公开解析端点
/// 完成网易云 / 酷狗换源；这里管理端点列表、启停、排序和连通性自检。
struct LxSourceView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var scripts: [LxScript] = LxScriptStore.shared.scripts
    @State private var newName = ""
    @State private var newURL = ""
    @State private var testing: [String: String] = [:]
    @State private var editMode: EditMode = .inactive

    var body: some View {
        List {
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
                Text("解析源（\(scripts.filter(\.enabled).count)/\(scripts.count) 启用）")
            } footer: {
                Text("洛雪自定义 JS 脚本依赖 QuickJS；iOS 版与 Coda 相同，不内置 JS 运行时，而是把同款解析端点作为“脚本”管理。顺序即自动换源的尝试顺序。")
            }

            Section {
                TextField("名称，例如「自建解析」", text: $newName)
                TextField("https://example.com/music", text: $newURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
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
                Text("添加")
            } footer: {
                Text("可以粘贴完整的 `.../wy_song_kw.php` 地址，会自动归一化成基础地址。")
            }

            Section {
                Button {
                    Task { await testAll() }
                } label: {
                    Label("自检全部解析源", systemImage: "waveform.path.ecg")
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
        .toolbar {
            EditButton()
        }
        .onAppear(perform: reload)
    }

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
    }

    private func testAll() async {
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
