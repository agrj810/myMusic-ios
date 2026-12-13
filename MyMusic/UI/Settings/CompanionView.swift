import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins
import CoreImage
import UniformTypeIdentifiers

/// 大屏 / 局域网面板：二维码房间码、设备互控、当前播放状态、歌单与文件传输。
struct CompanionView: View {
    var embedded = false
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @ObservedObject private var service = LanCompanionService.shared

    @State private var room = "8888"
    @State private var requestText = ""
    @State private var showFileImporter = false
    @State private var message: String?

    var body: some View {
        Group {
            if embedded { content } else { NavigationStack { content } }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.audio, .json],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                service.sendFile(url)
            case .failure(let error): message = error.localizedDescription
            }
        }
    }

    private var content: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                SettingsCard(title: "房间") {
                    Text("同一 Wi-Fi 下，一台设备创建房间，另一台输入同样的房间码加入。没有 tvOS 客户端，所谓“TV 点歌”使用这个同网面板。")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        TextField("房间码", text: $room)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                        Button(service.hosting || service.browsing ? "停止" : "创建") {
                            if service.hosting || service.browsing {
                                service.stop()
                            } else {
                                service.host(room: room)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.palette.primary)
                        .disabled(!service.hosting && !service.browsing && room.isEmpty)
                        Button("加入") { service.join(room: room) }
                            .buttonStyle(.bordered)
                            .disabled(service.hosting || service.browsing || room.isEmpty)
                    }
                    if !service.roomCode.isEmpty {
                        HStack(spacing: 14) {
                            if let image = qrImage(service.roomPayload) {
                                Image(uiImage: image)
                                    .interpolation(.none)
                                    .resizable()
                                    .frame(width: 92, height: 92)
                                    .background(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("房间码 \(service.roomCode)").font(.system(size: 15, weight: .bold))
                                Text(service.hosting ? "等待另一台设备加入" : "正在查找房间")
                                    .font(.system(size: 11)).foregroundStyle(theme.palette.onSurfaceVariant)
                                Text(service.roomPayload).font(.system(size: 9))
                                    .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.7)).lineLimit(1)
                            }
                        }
                    }
                }

                SettingsCard(title: "已连接设备") {
                    if service.peers.isEmpty {
                        Text(service.connected ? "连接建立中" : "还没有设备")
                            .font(.system(size: 12)).foregroundStyle(theme.palette.onSurfaceVariant)
                    } else {
                        ForEach(service.peers) { peer in
                            HStack {
                                Image(systemName: "iphone.radiowaves.left.and.right")
                                Text(peer.name).font(.system(size: 12, weight: .medium))
                                Spacer()
                                Text("已连接").font(.system(size: 10)).foregroundStyle(theme.palette.primary)
                            }
                        }
                    }
                }

                SettingsCard(title: "播放互控") {
                    HStack(spacing: 12) {
                        control("backward.fill", "上一首") { service.send(command: "previous") }
                        control("pause.fill", "暂停") { service.send(command: "pause") }
                        control("play.fill", "播放") { service.send(command: "play") }
                        control("forward.fill", "下一首") { service.send(command: "next") }
                    }
                    HStack(spacing: 8) {
                        action("发送当前状态", icon: "dot.radiowaves.left.and.right") {
                            let song = model.player.current
                            service.send(command: "state", payload: [
                                "title": song?.name ?? "",
                                "artist": song?.artist ?? "",
                                "album": song?.album ?? "",
                                "isPlaying": model.player.isPlaying ? "1" : "0"
                            ])
                        }
                        action("发送收藏", icon: "square.and.arrow.up") {
                            exportLibraryForPeer()
                        }
                    }
                    HStack(spacing: 8) {
                        TextField("点歌关键词", text: $requestText)
                            .textFieldStyle(.roundedBorder)
                        Button("点歌") {
                            let query = requestText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !query.isEmpty else { return }
                            service.send(command: "request", payload: ["query": query])
                            requestText = ""
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(theme.palette.primary)
                    }
                    action("发送文件 / 歌单 JSON", icon: "doc.badge.plus") { showFileImporter = true }
                }

                SettingsCard(title: "TV / K 歌面板预览") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.player.current?.name ?? "未在播放")
                            .font(.system(size: 24, weight: .bold)).lineLimit(2)
                        Text(model.player.current?.artist ?? "在另一台设备上点“发送当前状态”，这里会显示同步信息")
                            .font(.system(size: 12)).foregroundStyle(theme.palette.onSurfaceVariant)
                        if let now = model.player.current {
                            SongRow(song: now) {}
                        }
                    }
                    Text("这个预览就是外部大屏/同网面板的数据源；没有 tvOS target，因此不伪造电视端 UI。")
                        .font(.system(size: 11)).foregroundStyle(theme.palette.onSurfaceVariant)
                }

                if let message {
                    Text(message).font(.system(size: 12))
                        .foregroundStyle(theme.palette.onSurfaceVariant)
                }

                SettingsCard(title: "连接日志") {
                    if service.log.isEmpty {
                        Text("暂无日志").font(.system(size: 11))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                    } else {
                        ForEach(service.log, id: \.self) { line in
                            Text(line).font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(theme.palette.onSurfaceVariant)
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(theme.palette.surface)
        .navigationTitle("大屏与互控")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(label).font(.system(size: 10))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(theme.palette.primaryContainer,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .foregroundStyle(theme.palette.onPrimaryContainer)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func action(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(theme.palette.surfaceContainerHigh,
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .foregroundStyle(theme.palette.onSurface)
        }
        .buttonStyle(.plain)
    }

    private func exportLibraryForPeer() {
        do {
            let data = try PlaylistTransfer.exportJSON(liked: model.library.liked,
                                                      playlists: model.library.playlists)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("myMusic-library.json")
            try data.write(to: url, options: .atomic)
            service.sendFile(url)
        } catch {
            message = "导出失败：\(error.localizedDescription)"
        }
    }

    private func qrImage(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
