import Foundation

/// 私密相册数据模型。索引以 JSON 存 Documents/index.json，媒体文件存 Documents/Media/。

enum MediaKind: String, Codable {
    case image
    case video
}

struct Album: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var createdAt: Date

    init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

struct MediaItem: Identifiable, Codable, Equatable {
    var id: UUID
    var albumID: UUID
    /// Documents/Media/ 下的文件名，形如 <uuid>.<ext>
    var fileName: String
    var kind: MediaKind
    /// 导入时的原始文件名，仅用于展示/排查
    var originalName: String
    /// 原始拍摄/创建时间（系统相册 creationDate 或文件 EXIF），导出时写回
    var originalDate: Date?
    /// 原始 GPS 坐标，导出时写回
    var latitude: Double?
    var longitude: Double?
    /// 视频时长（秒），图片为 nil
    var duration: Double?
    var pixelWidth: Int?
    var pixelHeight: Int?
    var importedAt: Date

    var fileExtension: String {
        (fileName as NSString).pathExtension.lowercased()
    }

    /// 现有 AVPlayer 能播的格式；其余等第二批 VLC
    var isPlayableNow: Bool {
        kind == .video && ["mp4", "mov", "m4v"].contains(fileExtension)
    }
}

struct LibraryIndex: Codable {
    var version: Int = 1
    var albums: [Album] = []
    var items: [MediaItem] = []

    init(version: Int = 1, albums: [Album] = [], items: [MediaItem] = []) {
        self.version = version
        self.albums = albums
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // 旧索引没有 version 字段也能读；将来加字段保持宽容解码
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        albums = try container.decodeIfPresent([Album].self, forKey: .albums) ?? []
        items = try container.decodeIfPresent([MediaItem].self, forKey: .items) ?? []
    }
}

enum MediaFormat {
    static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "ts", "mts", "mpg", "mpeg", "wmv", "flv", "3gp",
    ]
    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "tiff", "tif", "dng",
    ]
    /// 系统相册能接收的格式（导出时据此过滤，mkv 等导出不了要明说）
    static let photosExportableExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "gif", "tiff", "tif", "dng",
        "mp4", "mov", "m4v", "3gp",
    ]

    static func kind(forExtension ext: String) -> MediaKind? {
        let e = ext.lowercased()
        if videoExtensions.contains(e) { return .video }
        if imageExtensions.contains(e) { return .image }
        return nil
    }

    static func durationText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}
