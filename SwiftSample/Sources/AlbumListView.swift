import SwiftUI

/// 相册列表：布局 1 原生分组，两列方卡，名称数量在封面下方
struct AlbumListView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var showSettings = false
    @State private var showNewAlbum = false
    @State private var newAlbumName = ""
    @State private var renaming: Album?
    @State private var renameText = ""
    @State private var deleting: Album?
    @State private var alertMessage: String?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                if store.albums.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 44))
                            .foregroundStyle(.secondary)
                        Text("还没有相册")
                            .font(.headline)
                        Text("点右上角 + 新建相册，再进去导入视频和图片。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 80)
                    .padding(.horizontal, 32)
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(store.albums) { album in
                            NavigationLink {
                                AlbumDetailView(albumID: album.id)
                            } label: {
                                albumCard(album)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    renameText = album.name
                                    renaming = album
                                } label: {
                                    Label("改名", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    deleting = album
                                } label: {
                                    Label("删除相册", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
            }
            .background(Color.black)
            .navigationTitle("相册")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        newAlbumName = ""
                        showNewAlbum = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .alert("新建相册", isPresented: $showNewAlbum) {
            TextField("相册名称", text: $newAlbumName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let name = newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
                store.createAlbum(name: name.isEmpty ? "未命名相册" : name)
            }
        }
        .alert("相册改名", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("相册名称", text: $renameText)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if let renaming,
                   !store.renameAlbum(id: renaming.id, name: renameText),
                   renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    alertMessage = "相册名不能为空。"
                }
                renaming = nil
            }
        }
        .alert("提示", isPresented: Binding(
            get: { alertMessage != nil || store.saveErrorMessage != nil },
            set: { if !$0 { alertMessage = nil; store.saveErrorMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage ?? store.saveErrorMessage ?? "")
        }
        .confirmationDialog(
            "删除相册「\(deleting?.name ?? "")」？",
            isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除相册和里面的全部内容", role: .destructive) {
                if let deleting { store.deleteAlbum(id: deleting.id) }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: {
            if let deleting {
                Text("里面有\(store.countText(of: deleting.id))，删了找不回来。系统相册里的原图不受影响。")
            }
        }
    }

    @ViewBuilder
    private func albumCard(_ album: Album) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let cover = store.coverItem(of: album.id) {
                        ThumbView(item: cover).id(cover.id)
                    } else {
                        ZStack {
                            LinearGradient(colors: Self.gradientColors(for: album.name),
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                            Image(systemName: "photo.on.rectangle")
                                .font(.system(size: 34))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(album.name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.top, 6)
            Text(store.countText(of: album.id))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    /// 空相册封面渐变：按名称稳定取色，同一相册每次颜色一致
    private static func gradientColors(for name: String) -> [Color] {
        let palettes: [[Color]] = [
            [.indigo, .purple], [.teal, .blue], [.orange, .pink],
            [.green, .teal], [.red, .orange], [.purple, .pink],
        ]
        let hash = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palettes[abs(hash) % palettes.count]
    }
}

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var mediaBytes: Int64?

    var body: some View {
        NavigationStack {
            Form {
                Section("存储") {
                    LabeledContent("相册", value: "\(store.albums.count) 个")
                    LabeledContent("媒体", value: "\(store.items.count) 项")
                    LabeledContent("媒体占用",
                                   value: mediaBytes.map(Self.bytesText) ?? "计算中…")
                }
                Section("关于") {
                    LabeledContent("版本", value: "0.2.0 (4) Swift 小样")
                    LabeledContent("播放引擎", value: "AVPlayer（VLC 第二批接）")
                    LabeledContent("界面", value: "SwiftUI + UIKit 播放页")
                }
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                // 逐项 stat 文件放后台算，不卡设置页渲染
                let items = store.items
                let mediaDir = store.mediaDir
                mediaBytes = await Task.detached(priority: .utility) {
                    var total: Int64 = 0
                    for item in items {
                        let path = mediaDir.appendingPathComponent(item.fileName).path
                        if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                           let size = attrs[.size] as? NSNumber {
                            total += size.int64Value
                        }
                    }
                    return total
                }.value
            }
        }
    }

    private static func bytesText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
