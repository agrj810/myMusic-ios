import SwiftUI

/// 歌曲“加入歌单”面板。与 Android 版的 bottom sheet 对应。
struct AddToPlaylistSheet: View {
    let songs: [Song]
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var showNewPlaylist = false
    @State private var newName = ""

    init(song: Song) { self.songs = [song] }
    init(songs: [Song]) { self.songs = songs }
    private var song: Song { songs.first ?? Song(id: "local:empty", name: "未命名歌曲") }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        RemoteImage(url: song.cover)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(song.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            Text(song.subtitle).font(.system(size: 12))
                                .foregroundStyle(theme.palette.onSurfaceVariant).lineLimit(1)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(theme.palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    Button {
                        showNewPlaylist = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 40, height: 40)
                                .background(theme.palette.primaryContainer, in: Circle())
                            Text("新建歌单").font(.system(size: 15, weight: .medium))
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)

                    ForEach(model.library.playlists) { playlist in
                        Button {
                            model.library.add(songs, to: playlist.id)
                            model.showToast("已加入「\(playlist.name)」")
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "music.note.list")
                                    .font(.system(size: 16))
                                    .frame(width: 40, height: 40)
                                    .background(theme.palette.secondaryContainer, in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name).font(.system(size: 15, weight: .medium)).lineLimit(1)
                                    Text("\(playlist.songs.count) 首").font(.system(size: 11))
                                        .foregroundStyle(theme.palette.onSurfaceVariant)
                                }
                                Spacer()
                                if songs.allSatisfy({ item in playlist.songs.contains(where: { $0.id == item.id }) }) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(theme.palette.primary)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    if model.library.playlists.isEmpty {
                        Text("还没有自建歌单，先新建一个吧")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.palette.onSurfaceVariant)
                            .padding(.vertical, 20)
                    }
                }
                .padding(16)
            }
            .background(theme.palette.surface)
            .navigationTitle("加入歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .alert("新建歌单", isPresented: $showNewPlaylist) {
                TextField("歌单名称", text: $newName)
                Button("创建") {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    model.library.createPlaylist(named: name)
                    newName = ""
                }
                Button("取消", role: .cancel) { newName = "" }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
