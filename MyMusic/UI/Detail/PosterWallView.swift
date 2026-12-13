import SwiftUI
import Combine

/// 歌单/榜单的海报墙：按封面铺成三列，点封面直接从那首开始播。
/// iOS 版把上游的空间相机简化成三份横向循环墙：
/// - 左右拖动到边缘后无动画回中，形成无限拖动；
/// - 打开“镜头漂移”后每 24 秒自动横移一屏，模拟电视空闲漂移。
struct PosterWallView: View {
    let title: String
    let songs: [Song]
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var page = 1
    @State private var driftEnabled = false
    @State private var driftMoving = false

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
    private let driftTimer = Timer.publish(every: 24, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            Group {
                if songs.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "rectangle.on.rectangle.slash")
                            .font(.system(size: 34))
                        Text("暂无海报").font(.system(size: 15, weight: .medium))
                    }
                    .foregroundStyle(theme.palette.onSurfaceVariant)
                } else {
                    TabView(selection: $page) {
                        ForEach(0..<3, id: \.self) { copy in
                            wallPage(copy, active: page == copy).tag(copy)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                }
            }
            .background(theme.palette.surface)
            .navigationTitle(title.isEmpty ? "海报墙" : "\(title) · 海报墙")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        driftEnabled.toggle()
                        if !driftEnabled { driftMoving = false }
                    } label: {
                        Image(systemName: driftEnabled ? "scope" : "arrow.left.and.right")
                    }
                    .accessibilityLabel(driftEnabled ? "停止镜头漂移" : "开始镜头漂移")
                }
            }
            .onChange(of: page) { value in
                guard !driftMoving, value == 0 || value == 2 else { return }
                // 三份内容完全一致，回中时关掉动画，用户看到的是同一面墙。
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { page = 1 }
                }
            }
            .onReceive(driftTimer) { _ in
                guard driftEnabled, !songs.isEmpty, !driftMoving else { return }
                driftMoving = true
                withAnimation(.easeInOut(duration: 12)) {
                    page = page == 2 ? 0 : page + 1
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 12.2) { driftMoving = false }
            }
        }
    }

    private func wallPage(_ copy: Int, active: Bool) -> some View {
        ScrollView(showsIndicators: false) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(songs.indices, id: \.self) { index in
                    Button {
                        model.play(songs, startAt: index)
                        dismiss()
                    } label: {
                        ZStack(alignment: .bottomLeading) {
                            RemoteImage(url: active ? songs[index].cover : nil)
                                .aspectRatio(0.72, contentMode: .fill)
                            LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(songs[index].name).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                                Text(songs[index].artist).font(.system(size: 10)).opacity(0.7).lineLimit(1)
                            }
                            .foregroundStyle(.white)
                            .padding(8)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .id("poster-\(copy)-\(index)")
                }
            }
            .padding(16)
        }
    }
}
