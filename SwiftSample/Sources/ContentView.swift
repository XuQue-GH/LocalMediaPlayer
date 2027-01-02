import SwiftUI
import UniformTypeIdentifiers
import PhotosUI
import CoreTransferable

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
    @State private var showPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var importError: String?
    @State private var importing = false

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
                                if ["mp4", "mov", "m4v"].contains(video.url.pathExtension.lowercased()) {
                                    playing = video
                                } else {
                                    importError = "小样没带 VLC 引擎，\(video.url.pathExtension.uppercased()) 播不了，正式版可以。"
                                }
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
                        Text("点右上角从文件或相册导入视频，就能试 Swift 播放页。MP4/MOV 能播；MKV/AVI 能导入但小样没带 VLC 引擎，播不了。")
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
                    Menu {
                        Button {
                            showImporter = true
                        } label: {
                            Label("从文件导入", systemImage: "folder")
                        }
                        Button {
                            showPhotos = true
                        } label: {
                            Label("从相册导入", systemImage: "photo.on.rectangle")
                        }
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
                      allowedContentTypes: Self.importTypes,
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                importing = true
                Task.detached(priority: .userInitiated) {
                    var copied: [URL] = []
                    var failed = 0
                    for url in urls {
                        if let dest = Self.copyToDocuments(url) { copied.append(dest) }
                        else { failed += 1 }
                    }
                    await MainActor.run {
                        videos.append(contentsOf: copied.map { ImportedVideo(url: $0) })
                        importing = false
                        if failed > 0 { importError = "\(failed) 个文件没能复制进来，换个位置再试。" }
                    }
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItems,
                      maxSelectionCount: 10, matching: .videos)
        .onChange(of: photoItems) { items in
            guard !items.isEmpty else { return }
            Task { await importFromPhotos(items) }
        }
        .alert("提示", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .fullScreenCover(item: $playing) { video in
            PlayerView(url: video.url) { playing = nil }
                .ignoresSafeArea()
        }
        .overlay {
            if importing {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("导入中…").font(.footnote)
                }
                .padding(20)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .onAppear(perform: loadDocuments)
    }

    private static var importTypes: [UTType] {
        var types: [UTType] = [.movie, .video]
        for ext in ["mkv", "avi", "webm", "ts", "m4v"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        return types
    }

    private func importFromPhotos(_ items: [PhotosPickerItem]) async {
        await MainActor.run { importing = true }
        var failed = 0
        for item in items {
            do {
                if let movie = try await item.loadTransferable(type: MovieFile.self) {
                    await MainActor.run { videos.append(ImportedVideo(url: movie.url)) }
                } else { failed += 1 }
            } catch { failed += 1 }
        }
        await MainActor.run {
            importing = false
            photoItems = []
            if failed > 0 { importError = "\(failed) 个视频没能从相册导入。" }
        }
    }

    private func documentsDir() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private func loadDocuments() {
        let exts = ["mp4", "mov", "m4v", "mkv", "avi", "webm", "ts"]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: documentsDir(), includingPropertiesForKeys: nil)) ?? []
        videos = files
            .filter { exts.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { ImportedVideo(url: $0) }
    }

    private static func copyToDocuments(_ url: URL) -> URL? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var dest = docs.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            dest = docs.appendingPathComponent(
                "\(UUID().uuidString.prefix(8))-\(url.lastPathComponent)")
        }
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
                    LabeledContent("版本", value: "0.1.1 (2) Swift 小样")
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


struct MovieFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            var dest = docs.appendingPathComponent(received.file.lastPathComponent)
            if FileManager.default.fileExists(atPath: dest.path) {
                dest = docs.appendingPathComponent(
                    "\(UUID().uuidString.prefix(8))-\(received.file.lastPathComponent)")
            }
            try FileManager.default.copyItem(at: received.file, to: dest)
            return MovieFile(url: dest)
        }
    }
}
