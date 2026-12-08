import SwiftUI

/// 歌单/榜单的海报墙：按封面铺成三列，点封面直接从那首开始播。
/// 对应上游详情页右上角的“海报墙”入口。
struct PosterWallView: View {
    let title: String
    let songs: [Song]
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(songs.indices, id: \.self) { index in
                        Button {
                            model.play(songs, startAt: index)
                            dismiss()
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                RemoteImage(url: songs[index].cover)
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
                    }
                }
                .padding(16)
            }
            .background(theme.palette.surface)
            .navigationTitle(title.isEmpty ? "海报墙" : "\(title) · 海报墙")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
