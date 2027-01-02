import SwiftUI
import UniformTypeIdentifiers

struct Album: Identifiable {
    let id = UUID()
    let name: String
    let count: String
    let colors: [Color]
    let symbol: String
}

struct ImportedVideo: Identifiable {
    let id = UUID()
    let url: URL
    var name: String { url.deletingPathExtension().lastPathComponent }
}

struct ContentView: View {
    @State private var showSettings = false
    @State private var showImporter = false
    @State private var videos: [ImportedVideo] = []
    @State private var playing: ImportedVideo?

    private let albums: [Album] = [
        Album(name: "电影", count: "128 个视频", colors: [.indigo, .purple], symbol: "film"),
        Album(name: "剧集", count: "86 个视频", colors: [.teal, .blue], symbol: "play.rectangle"),
        Album(name: "旅行", count: "42 视频 · 18 图片", colors: [.orange, .pink], symbol: "airplane"),
        Album(name: "家人", count: "23 视频 · 64 图片", colors: [.green, .teal], symbol: "person.2"),
        Album(name: "下载", count: "空相册", colors: [.gray, .black], symbol: "arrow.down.circle"),
        Album(name: "收藏", count: "9 个视频", colors: [.red, .orange], symbol: "heart"),
    ]

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(albums) { album in
                            VStack(alignment: .leading, spacing: 2) {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(LinearGradient(colors: album.colors,
                                                         startPoint: .topLeading,
                                                         endPoint: .bottomTrailing))
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay(
                                        Image(systemName: album.symbol)
                                            .font(.system(size: 34))
                                            .foregroundStyle(.white.opacity(0.85))
                                    )
                                Text(album.name)
                                    .font(.system(size: 15, weight: .semibold))
                                    .lineLimit(1)
                                    .padding(.top, 6)
                                Text(album.count)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }

                    if !videos.isEmpty {
                        Text("已导入（点开播放）")
                            .font(.headline)
                        ForEach(videos) { video in
                            Button {
                                playing = video
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "play.circle.fill")
                                        .font(.title2)
                                    Text(video.name).lineLimit(1)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(14)
                                .background(Color(.secondarySystemGroupedBackground),
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Text("点右上角导入一个 MP4/MOV，就能试 Swift 播放页（UIKit 嵌在 SwiftUI 里）。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .background(Color.black)
            .navigationTitle("相册")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "square.and.arrow.down")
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
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.movie, .video],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls {
                if let copied = copyToDocuments(url) {
                    videos.append(ImportedVideo(url: copied))
                }
            }
        }
        .fullScreenCover(item: $playing) { video in
            PlayerView(url: video.url) { playing = nil }
                .ignoresSafeArea()
        }
        .onAppear(perform: loadDocuments)
    }

    private func documentsDir() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private func loadDocuments() {
        let exts = ["mp4", "mov", "m4v"]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: documentsDir(), includingPropertiesForKeys: nil)) ?? []
        videos = files
            .filter { exts.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { ImportedVideo(url: $0) }
    }

    private func copyToDocuments(_ url: URL) -> URL? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = documentsDir().appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            return dest
        } catch {
            return nil
        }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("存储") {
                    LabeledContent("媒体占用", value: "小样未统计")
                }
                Section("关于") {
                    LabeledContent("版本", value: "0.1.0 (1) Swift 小样")
                    LabeledContent("播放引擎", value: "AVPlayer")
                    LabeledContent("界面", value: "SwiftUI + UIKit 播放页")
                }
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
