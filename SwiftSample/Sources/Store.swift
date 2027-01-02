import Foundation
import AVFoundation
import ImageIO

/// 相册/条目索引与文件管理。所有变更先改索引落盘，再清文件，
/// 崩溃时最多留孤儿文件，不会留下指向不存在文件的条目。
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var albums: [Album] = []
    @Published private(set) var items: [MediaItem] = []
    /// 索引落盘失败时给界面弹的错误（不能假装保存成功）
    @Published var saveErrorMessage: String?

    private let fm = FileManager.default

    var documentsDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    /// 媒体与索引放 Application Support：不进「文件」App、不开文件共享，私密相册定位
    var supportDir: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    var mediaDir: URL { supportDir.appendingPathComponent("Media", isDirectory: true) }
    var thumbsDir: URL {
        fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Thumbs", isDirectory: true)
    }
    private var indexURL: URL { supportDir.appendingPathComponent("index.json") }
    private var backupURL: URL { supportDir.appendingPathComponent("index.json.bak") }

    init() {
        try? fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: thumbsDir, withIntermediateDirectories: true)
        migrateFromDocumentsIfNeeded()
        load()
        migrateLegacyFiles()
        reconcileOrphans()
    }

    /// 早期版本把索引/Media 放在 Documents：整体搬到 Application Support（只搬一次）
    private func migrateFromDocumentsIfNeeded() {
        let oldIndex = documentsDir.appendingPathComponent("index.json")
        let oldMedia = documentsDir.appendingPathComponent("Media", isDirectory: true)
        if fm.fileExists(atPath: oldIndex.path), !fm.fileExists(atPath: indexURL.path) {
            try? fm.moveItem(at: oldIndex, to: indexURL)
            let oldBackup = documentsDir.appendingPathComponent("index.json.bak")
            if fm.fileExists(atPath: oldBackup.path) {
                try? fm.moveItem(at: oldBackup, to: backupURL)
            }
        }
        if let files = try? fm.contentsOfDirectory(at: oldMedia, includingPropertiesForKeys: nil) {
            for file in files {
                let dest = mediaDir.appendingPathComponent(file.lastPathComponent)
                if !fm.fileExists(atPath: dest.path) {
                    try? fm.moveItem(at: file, to: dest)
                }
            }
        }
    }

    // MARK: - 查询

    func album(id: UUID) -> Album? { albums.first { $0.id == id } }

    func items(in albumID: UUID) -> [MediaItem] {
        items.filter { $0.albumID == albumID }
            .sorted { $0.importedAt > $1.importedAt }
    }

    func coverItem(of albumID: UUID) -> MediaItem? {
        items(in: albumID).first
    }

    func countText(of albumID: UUID) -> String {
        let list = items.filter { $0.albumID == albumID }
        if list.isEmpty { return "空相册" }
        let videos = list.filter { $0.kind == .video }.count
        let images = list.count - videos
        if videos > 0 && images > 0 { return "\(videos) 视频 · \(images) 图片" }
        if videos > 0 { return "\(videos) 个视频" }
        return "\(images) 张图片"
    }

    func fileURL(for item: MediaItem) -> URL {
        mediaDir.appendingPathComponent(item.fileName)
    }

    func thumbURL(for item: MediaItem) -> URL {
        thumbsDir.appendingPathComponent("\(item.id.uuidString).jpg")
    }

    /// 媒体文件总占用（字节），设置页展示
    func totalMediaBytes() -> Int64 {
        var total: Int64 = 0
        for item in items {
            if let attrs = try? fm.attributesOfItem(atPath: fileURL(for: item).path),
               let size = attrs[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }

    // MARK: - 相册增删改

    @discardableResult
    func createAlbum(name: String) -> Album {
        let album = Album(name: name)
        albums.append(album)
        save()
        return album
    }

    @discardableResult
    func renameAlbum(id: UUID, name: String) -> Bool {
        guard let i = albums.firstIndex(where: { $0.id == id }) else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        albums[i].name = trimmed
        return save()
    }

    /// 删相册：索引先落盘，再删该相册全部媒体文件与缩略图
    func deleteAlbum(id: UUID) {
        let doomed = items.filter { $0.albumID == id }
        let oldAlbums = albums
        let oldItems = items
        items.removeAll { $0.albumID == id }
        albums.removeAll { $0.id == id }
        guard save() else {
            albums = oldAlbums
            items = oldItems
            return // 索引没落盘就不删文件，避免重启后条目复活指向空文件
        }
        for item in doomed { removeFiles(of: item) }
    }

    // MARK: - 条目增删移

    func addItems(_ newItems: [MediaItem]) {
        // 相册已被删的条目不入库，避免无主孤儿（调用方负责清文件）
        let valid = newItems.filter { album(id: $0.albumID) != nil }
        guard !valid.isEmpty else { return }
        items.append(contentsOf: valid)
        save()
    }

    func deleteItems(ids: Set<UUID>) {
        let doomed = items.filter { ids.contains($0.id) }
        guard !doomed.isEmpty else { return }
        let oldItems = items
        items.removeAll { ids.contains($0.id) }
        guard save() else {
            items = oldItems
            return
        }
        for item in doomed { removeFiles(of: item) }
    }

    /// 移动到其他相册；目标是自己所在相册的条目自动跳过
    func moveItems(ids: Set<UUID>, to albumID: UUID) {
        var changed = false
        for i in items.indices where ids.contains(items[i].id) && items[i].albumID != albumID {
            items[i].albumID = albumID
            changed = true
        }
        if changed { save() }
    }

    private func removeFiles(of item: MediaItem) {
        try? fm.removeItem(at: fileURL(for: item))
        try? fm.removeItem(at: thumbURL(for: item))
    }

    // MARK: - 索引读写（原子写 + .bak 备份 + 损坏容错）

    private func load() {
        if let index = readIndex(at: indexURL) {
            albums = index.albums
            items = index.items
            return
        }
        if fm.fileExists(atPath: indexURL.path) {
            // 主索引损坏：先留证改名，再试备份，绝不直接覆盖丢数据
            let stamp = Int(Date().timeIntervalSince1970)
            try? fm.moveItem(at: indexURL,
                             to: supportDir.appendingPathComponent("index.corrupt-\(stamp).json"))
        }
        // 主索引缺失或损坏：先试备份，再扫孤儿，绝不当首次启动把媒体埋了
        if let index = readIndex(at: backupURL) {
            albums = index.albums
            items = index.items
            save()
            return
        }
        recoverOrphanMedia()
    }

    private func readIndex(at url: URL) -> LibraryIndex? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { dec in
            let text = try dec.singleValueContainer().decode(String.self)
            if let date = Self.isoFormatter.date(from: text) { return date }
            if let date = Self.isoPlainFormatter.date(from: text) { return date }
            throw DecodingError.dataCorrupted(
                .init(codingPath: dec.codingPath, debugDescription: "bad date \(text)"))
        }
        return try? decoder.decode(LibraryIndex.self, from: data)
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let isoPlainFormatter = ISO8601DateFormatter()

    @discardableResult
    func save() -> Bool {
        let index = LibraryIndex(albums: albums, items: items)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, enc in
            var container = enc.singleValueContainer()
            try container.encode(Self.isoFormatter.string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys]
        do {
            let data = try encoder.encode(index)
            // 备份当前可读索引：读出字节原子写 .bak，没有「先删备份」的空窗
            if readIndex(at: indexURL) != nil,
               let current = try? Data(contentsOf: indexURL) {
                try? current.write(to: backupURL, options: [.atomic])
            }
            try data.write(to: indexURL, options: [.atomic])
            saveErrorMessage = nil
            return true
        } catch {
            saveErrorMessage = "保存失败：\(error.localizedDescription) 刚才的改动可能没存住，检查一下手机存储空间。"
            return false
        }
    }

    /// 索引全坏时：Media/ 里的文件全部收进「已导入」相册
    private func recoverOrphanMedia() {
        let files = (try? fm.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: nil)) ?? []
        let media = files.filter { MediaFormat.kind(forExtension: $0.pathExtension) != nil }
        guard !media.isEmpty else { albums = []; items = []; return }
        let album = Album(name: "已导入")
        albums = [album]
        items = media.map { url in
            MediaItem(id: UUID(), albumID: album.id, fileName: url.lastPathComponent,
                      kind: MediaFormat.kind(forExtension: url.pathExtension) ?? .video,
                      originalName: url.lastPathComponent, originalDate: nil,
                      latitude: nil, longitude: nil, duration: nil,
                      pixelWidth: nil, pixelHeight: nil, importedAt: Date())
        }
        save()
        Task { await self.backfillProbes(ids: Set(items.map { $0.id })) }
    }

    // MARK: - 旧小样迁移

    /// 0.1.x 把导入文件散放在 Documents 根目录。把它们移进 Media/ 并归入「已导入」相册。
    private func migrateLegacyFiles() {
        let markerKey = "legacyDocumentsMigrated.v1"
        if UserDefaults.standard.bool(forKey: markerKey) { return }
        defer {
            // 全部处理完才标记；中途失败下次启动重试
            if !migrationHadFailure {
                UserDefaults.standard.set(true, forKey: markerKey)
            }
        }
        let known = Set(items.map { $0.fileName })
        let rootFiles = (try? fm.contentsOfDirectory(
            at: documentsDir, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        var legacy: [(url: URL, kind: MediaKind)] = []
        for url in rootFiles {
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isFile, let kind = MediaFormat.kind(forExtension: url.pathExtension),
                  !known.contains(url.lastPathComponent) else { continue }
            legacy.append((url, kind))
        }
        guard !legacy.isEmpty else { return }

        let album = albums.first { $0.name == "已导入" } ?? createAlbum(name: "已导入")
        var migrated: [MediaItem] = []
        for (url, kind) in legacy {
            let ext = url.pathExtension.lowercased()
            let id = UUID()
            let fileName = "\(id.uuidString).\(ext)"
            let dest = mediaDir.appendingPathComponent(fileName)
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? nil
            do {
                try fm.moveItem(at: url, to: dest)
            } catch {
                migrationHadFailure = true
                continue // 移不动就留原地，下次启动再试，不丢
            }
            migrated.append(MediaItem(
                id: id, albumID: album.id, fileName: fileName, kind: kind,
                originalName: url.lastPathComponent, originalDate: created,
                latitude: nil, longitude: nil, duration: nil,
                pixelWidth: nil, pixelHeight: nil, importedAt: Date()))
        }
        if !migrated.isEmpty {
            items.append(contentsOf: migrated)
            save()
            // 时长/尺寸后台补齐后回写索引
            Task { await self.backfillProbes(ids: Set(migrated.map { $0.id })) }
        }
    }

    private var migrationHadFailure = false

    /// 启动对账：Media/ 里有文件但索引里没有的（导入/迁移中途被杀），收进「已导入」不丢
    private func reconcileOrphans() {
        let known = Set(items.map { $0.fileName })
        let files = (try? fm.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: nil)) ?? []
        let orphans = files.filter {
            !known.contains($0.lastPathComponent)
                && MediaFormat.kind(forExtension: $0.pathExtension) != nil
        }
        guard !orphans.isEmpty else { return }
        let album = albums.first { $0.name == "已导入" } ?? createAlbum(name: "已导入")
        let recovered = orphans.map { url in
            MediaItem(id: UUID(), albumID: album.id, fileName: url.lastPathComponent,
                      kind: MediaFormat.kind(forExtension: url.pathExtension) ?? .video,
                      originalName: url.lastPathComponent, originalDate: nil,
                      latitude: nil, longitude: nil, duration: nil,
                      pixelWidth: nil, pixelHeight: nil, importedAt: Date())
        }
        items.append(contentsOf: recovered)
        save()
        Task { await self.backfillProbes(ids: Set(recovered.map { $0.id })) }
    }

    /// 为缺时长/尺寸的条目补探测（迁移、孤儿恢复后用）
    func backfillProbes(ids: Set<UUID>) async {
        var changed = false
        for id in ids {
            guard let item = items.first(where: { $0.id == id }) else { continue }
            let probe = await MediaProbe.probe(url: fileURL(for: item), kind: item.kind)
            // await 期间数组可能被删/移，必须按 id 重新定位，禁止用旧下标
            guard let i = items.firstIndex(where: { $0.id == id }) else { continue }
            if items[i].duration == nil { items[i].duration = probe.duration }
            if items[i].pixelWidth == nil { items[i].pixelWidth = probe.width }
            if items[i].pixelHeight == nil { items[i].pixelHeight = probe.height }
            changed = true
        }
        if changed { save() }
    }
}

/// 媒体基本信息探测：视频时长/尺寸、图片尺寸。不读全文件进内存。
enum MediaProbe {
    struct Result {
        var duration: Double?
        var width: Int?
        var height: Int?
    }

    static func probe(url: URL, kind: MediaKind) async -> Result {
        switch kind {
        case .image:
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            else { return Result() }
            var w = props[kCGImagePropertyPixelWidth] as? Int
            var h = props[kCGImagePropertyPixelHeight] as? Int
            // EXIF 方向 5-8 时宽高互换
            if let orientation = props[kCGImagePropertyOrientation] as? Int, (5...8).contains(orientation) {
                swap(&w, &h)
            }
            return Result(duration: nil, width: w, height: h)
        case .video:
            let asset = AVURLAsset(url: url)
            var result = Result()
            if let duration = try? await asset.load(.duration), duration.isNumeric {
                result.duration = duration.seconds
            }
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize),
               let transform = try? await track.load(.preferredTransform) {
                let applied = size.applying(transform)
                result.width = Int(abs(applied.width).rounded())
                result.height = Int(abs(applied.height).rounded())
            }
            return result
        }
    }
}
