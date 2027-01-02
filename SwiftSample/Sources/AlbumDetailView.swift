import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers

/// 相册内页：视频+图片混排网格、导入、多选管理（移动/导出/删除）
struct AlbumDetailView: View {
    let albumID: UUID
    @EnvironmentObject private var store: LibraryStore

    @State private var selectionMode = false
    @State private var selected: Set<UUID> = []

    @State private var showPhotosPicker = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false

    @State private var busyText: String?
    @State private var alertMessage: String?

    @State private var pendingOriginalIdentifiers: [String] = []
    @State private var deleteOriginalMessage = ""
    @State private var showDeleteOriginalPrompt = false

    @State private var playingItem: MediaItem?
    @State private var viewingItem: MediaItem?

    @State private var deleteCandidateIDs: [UUID] = []
    @State private var showMoveSheet = false
    @State private var showRename = false
    @State private var renameText = ""

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
    ]

    private var album: Album? { store.album(id: albumID) }
    private var items: [MediaItem] { store.items(in: albumID) }
    private var otherAlbums: [Album] { store.albums.filter { $0.id != albumID } }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var deletedView: some View {
        VStack(spacing: 10) {
            Image(systemName: "trash")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("这个相册已删除")
                .foregroundStyle(.secondary)
        }
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("空相册")
                .font(.headline)
            Text("点右上角导入图标，从相册或文件导入视频和图片。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
    }

    private var gridView: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(items) { item in
                    cell(item)
                }
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private var content: some View {
        Group {
            if album == nil {
                deletedView
            } else if items.isEmpty {
                emptyView
            } else {
                gridView
            }
        }
        .background(Color.black)
        .navigationTitle(album?.name ?? "相册")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busyText != nil)
        .toolbar { toolbarContent }
        .safeAreaInset(edge: .bottom) {
            if selectionMode { selectionBar }
        }
        .overlay { busyOverlay }
        .photosPicker(isPresented: $showPhotosPicker, selection: $photoItems,
                      maxSelectionCount: 100, matching: .any(of: [.images, .videos]))
        .onChange(of: photoItems) { newItems in
            guard !newItems.isEmpty else { return }
            photoItems = []
            Task { await importFromPhotos(newItems) }
        }
        .fileImporter(isPresented: $showFileImporter,
                      allowedContentTypes: Self.importTypes,
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task { await importFromFiles(urls) }
            case .failure(let error):
                let nsError = error as NSError
                // 用户取消选择不弹错误
                if !(nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError) {
                    alertMessage = error.localizedDescription
                }
            }
        }
        .fullScreenCover(item: $playingItem) { item in
            PlayerView(url: store.fileURL(for: item)) { playingItem = nil }
                .ignoresSafeArea()
        }
        .fullScreenCover(item: $viewingItem) { item in
            ImageViewer(item: item)
        }
        .sheet(isPresented: $showMoveSheet) { moveSheet }
        .alert("相册改名", isPresented: $showRename) {
            TextField("相册名称", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if !store.renameAlbum(id: albumID, name: renameText),
                   renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    alertMessage = "相册名不能为空。"
                }
            }
        }
        .alert("删除系统相册原图？", isPresented: $showDeleteOriginalPrompt) {
            Button("删除原图", role: .destructive) {
                let identifiers = pendingOriginalIdentifiers
                pendingOriginalIdentifiers = []
                Task { await deleteOriginals(identifiers) }
            }
            Button("保留", role: .cancel) { pendingOriginalIdentifiers = [] }
        } message: {
            Text(deleteOriginalMessage)
        }
        .confirmationDialog(
            "删除选中的 \(deleteCandidateIDs.count) 项？",
            isPresented: Binding(
                get: { !deleteCandidateIDs.isEmpty },
                set: { if !$0 { deleteCandidateIDs = [] } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                store.deleteItems(ids: Set(deleteCandidateIDs))
                selected.subtract(deleteCandidateIDs)
                deleteCandidateIDs = []
                if items.isEmpty { selectionMode = false }
            }
            Button("取消", role: .cancel) { deleteCandidateIDs = [] }
        } message: {
            Text("只删这个相册里的副本，系统相册里的原图不受影响。删了找不回来。")
        }
        .alert("保存失败", isPresented: Binding(
            get: { store.saveErrorMessage != nil },
            set: { if !$0 { store.saveErrorMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(store.saveErrorMessage ?? "")
        }
        .alert("提示", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    // MARK: - 工具栏与多选底栏

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if selectionMode {
                Button("完成") {
                    selectionMode = false
                    selected = []
                }
            } else {
                Menu {
                    Button {
                        guard busyText == nil else { return }
                        Task {
                            // 必须在选图前拿到相册权限，PHPicker 才给 assetIdentifier，
                            // 否则首次导入拿不到原始时间/GPS、也删不了原图
                            _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                            showPhotosPicker = true
                        }
                    } label: {
                        Label("从相册导入", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        if busyText == nil { showFileImporter = true }
                    } label: {
                        Label("从文件导入", systemImage: "folder")
                    }
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                Menu {
                    Button {
                        selectionMode = true
                    } label: {
                        Label("选择", systemImage: "checkmark.circle")
                    }
                    .disabled(items.isEmpty)
                    Button {
                        renameText = album?.name ?? ""
                        showRename = true
                    } label: {
                        Label("相册改名", systemImage: "pencil")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 0) {
            barButton(title: "移动", systemImage: "folder") {
                showMoveSheet = true
            }
            barButton(title: "导出", systemImage: "square.and.arrow.up") {
                let targets = items.filter { selected.contains($0.id) }
                Task { await exportItems(targets) }
            }
            barButton(title: "删除", systemImage: "trash", destructive: true) {
                deleteCandidateIDs = Array(selected)
            }
        }
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .disabled(selected.isEmpty || busyText != nil)
        .opacity(selected.isEmpty ? 0.5 : 1)
    }

    private func barButton(title: String, systemImage: String,
                           destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                Text(selected.isEmpty ? title : "\(title) (\(selected.count))")
                    .font(.caption)
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(destructive ? Color.red : Color.primary)
        }
    }

    private var moveSheet: some View {
        NavigationStack {
            Group {
                if otherAlbums.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "folder")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("没有其他相册，先回列表新建一个。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    List(otherAlbums) { target in
                        Button {
                            store.moveItems(ids: selected, to: target.id)
                            selected = []
                            selectionMode = false
                            showMoveSheet = false
                        } label: {
                            HStack {
                                Image(systemName: "folder")
                                Text(target.name).foregroundStyle(.primary)
                                Spacer()
                                Text(store.countText(of: target.id))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("移动到")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { showMoveSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var busyOverlay: some View {
        if let busyText {
            ZStack {
                Color.black.opacity(0.45).ignoresSafeArea()
                VStack(spacing: 10) {
                    ProgressView()
                    Text(busyText).font(.footnote)
                }
                .padding(20)
                .background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    // MARK: - 网格单元

    @ViewBuilder
    private func cell(_ item: MediaItem) -> some View {
        Button {
            tap(item)
        } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { ThumbView(item: item) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if item.kind == .video {
                        HStack(spacing: 3) {
                            Image(systemName: "play.fill").font(.system(size: 8))
                            if let duration = item.duration {
                                Text(MediaFormat.durationText(duration))
                                    .font(.system(size: 11, weight: .medium))
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.55),
                                    in: Capsule())
                        .padding(6)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if selectionMode {
                        Image(systemName: selected.contains(item.id)
                              ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22))
                            .foregroundStyle(selected.contains(item.id) ? Color.accentColor : .white)
                            .shadow(color: .black.opacity(0.5), radius: 2)
                            .padding(6)
                    }
                }
                .overlay {
                    if selectionMode && selected.contains(item.id) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.accentColor, lineWidth: 3)
                    }
                }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !selectionMode {
                Button {
                    selectionMode = true
                    selected = [item.id]
                } label: {
                    Label("选择", systemImage: "checkmark.circle")
                }
                Menu {
                    if otherAlbums.isEmpty {
                        Button("没有其他相册") {}.disabled(true)
                    } else {
                        ForEach(otherAlbums) { target in
                            Button(target.name) {
                                store.moveItems(ids: [item.id], to: target.id)
                            }
                        }
                    }
                } label: {
                    Label("移动到", systemImage: "folder")
                }
                Button {
                    Task { await exportItems([item]) }
                } label: {
                    Label("导出回系统相册", systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) {
                    deleteCandidateIDs = [item.id]
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
        }
    }

    private func tap(_ item: MediaItem) {
        if selectionMode {
            if selected.contains(item.id) { selected.remove(item.id) }
            else { selected.insert(item.id) }
            return
        }
        switch item.kind {
        case .image:
            viewingItem = item
        case .video:
            if item.isPlayableNow {
                playingItem = item
            } else {
                alertMessage = "\(item.fileExtension.uppercased()) 第二批接 VLC 后可播，现在先存着。"
            }
        }
    }

    // MARK: - 导入/导出/删原图动作

    private func importFromPhotos(_ pickerItems: [PhotosPickerItem]) async {
        busyText = "导入中 0/\(pickerItems.count)"
        let result = await Importer.importFromPhotos(
            items: pickerItems, albumID: albumID, store: store
        ) { text in
            busyText = text
        }
        busyText = nil

        if !result.originalIdentifiers.isEmpty {
            // 每次从相册导入完都问删不删原图（Xu 定版，不进设置）
            var message = "已导入 \(result.imported) 项。"
            if result.failed > 0 { message += "\(result.failed) 项导入失败。" }
            if result.originalsUnreachable > 0 {
                message += "其中 \(result.originalsUnreachable) 项因相册权限有限定位不到原图，删不了。"
            }
            message += "系统相册里的原图要删掉吗？删了会进系统「最近删除」，30 天内能恢复。"
            deleteOriginalMessage = message
            pendingOriginalIdentifiers = result.originalIdentifiers
            showDeleteOriginalPrompt = true
        } else if result.authorizationDenied && result.imported > 0 {
            alertMessage = "已导入 \(result.imported) 项。没给相册权限，所以拿不到原始拍摄时间/位置，也删不了系统相册原图。"
                + (result.failed > 0 ? "\(result.failed) 项导入失败。" : "")
        } else if result.originalsUnreachable > 0 && result.imported > 0 {
            alertMessage = "已导入 \(result.imported) 项。相册权限有限，定位不到系统相册原图，所以没法删原图；原始拍摄时间/位置也可能缺失。"
                + (result.failed > 0 ? "\(result.failed) 项导入失败。" : "")
        } else if result.failed > 0 {
            alertMessage = "已导入 \(result.imported) 项，\(result.failed) 项导入失败。"
        }
    }

    private func importFromFiles(_ urls: [URL]) async {
        busyText = "导入中 0/\(urls.count)"
        let result = await Importer.importFromFiles(
            urls: urls, albumID: albumID, store: store
        ) { text in
            busyText = text
        }
        busyText = nil
        if result.failed > 0 {
            alertMessage = "已导入 \(result.imported) 项，\(result.failed) 项导入失败（格式不支持或读不到文件）。"
        }
    }

    private func deleteOriginals(_ identifiers: [String]) async {
        busyText = "删除原图中…"
        let failure = await Importer.deleteOriginals(identifiers: identifiers)
        busyText = nil
        alertMessage = failure ?? "原图已删除，在系统「最近删除」里保留 30 天。"
    }

    private func exportItems(_ targets: [MediaItem]) async {
        guard !targets.isEmpty else { return }
        busyText = "导出中…"
        let result = await Importer.exportToPhotos(items: targets, store: store) { text in
            busyText = text
        }
        busyText = nil
        var parts: [String] = []
        if result.exported > 0 {
            var text = "已导出 \(result.exported) 项回系统相册。"
            if result.exportedWithMetadata == result.exported {
                text += "拍摄时间和位置按原始信息写回。"
            } else if result.exportedWithMetadata > 0 {
                text += "其中 \(result.exportedWithMetadata) 项带原始拍摄时间/位置并已写回，其余没有原始信息。"
            } else {
                text += "这些项没有原始拍摄时间/位置记录，系统相册里会显示导出时间。"
            }
            parts.append(text)
            selected.subtract(targets.map { $0.id })
            if selected.isEmpty { selectionMode = false }
        }
        if result.skippedUnsupported > 0 {
            parts.append("\(result.skippedUnsupported) 项格式系统相册不接收（如 MKV），没导出。")
        }
        if let error = result.errorMessage { parts.append(error) }
        if !parts.isEmpty { alertMessage = parts.joined(separator: "\n") }
    }

    private static var importTypes: [UTType] {
        var types: [UTType] = [.image, .movie, .video]
        for ext in ["mkv", "avi", "webm", "ts", "mts", "wmv", "flv", "webp"] {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        return types
    }
}
