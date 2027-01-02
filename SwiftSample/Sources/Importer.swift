import Foundation
import SwiftUI
import Photos
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers
import ImageIO
import CoreLocation

/// 导入/导出/删原图。原则：原文件原样拷贝不转码；大文件只走文件拷贝，禁止 Data 全量读入。
@MainActor
enum Importer {
    typealias Progress = @MainActor (String) -> Void

    struct PhotosResult {
        var imported = 0
        var failed = 0
        /// 成功导入且能在系统相册定位到的原图标识，删原图时用
        var originalIdentifiers: [String] = []
        /// 相册授权被拒：导入走了兜底拷贝，拿不到原始时间/位置，也删不了原图
        var authorizationDenied = false
        /// 走了兜底拷贝、定位不到系统相册原图的项数（有限权限等），这些删不了原图
        var originalsUnreachable = 0
    }

    struct FilesResult {
        var imported = 0
        var failed = 0
    }

    // MARK: - 从系统相册导入

    static func importFromPhotos(items: [PhotosPickerItem], albumID: UUID,
                                 store: LibraryStore, progress: Progress) async -> PhotosResult {
        var result = PhotosResult()
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        let canAccessLibrary = (status == .authorized || status == .limited)
        if !canAccessLibrary { result.authorizationDenied = true }

        var collected: [MediaItem] = []
        defer { store.addItems(collected) }
        for (index, pickerItem) in items.enumerated() {
            progress("导入中 \(index + 1)/\(items.count)")
            var asset: PHAsset?
            if canAccessLibrary, let identifier = pickerItem.itemIdentifier {
                asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
            }
            do {
                let item: MediaItem
                if let asset {
                    item = try await importAsset(asset, albumID: albumID, store: store)
                    if let identifier = pickerItem.itemIdentifier {
                        result.originalIdentifiers.append(identifier)
                    }
                } else {
                    // 授权被拒或定位不到资产：用选择器给的文件兜底拷贝（无原始元数据）
                    item = try await importPickedFile(pickerItem, albumID: albumID, store: store)
                    result.originalsUnreachable += 1
                }
                guard store.album(id: albumID) != nil else {
                    // 相册在导入中被删：清掉刚拷的文件，不留无主孤儿
                    try? FileManager.default.removeItem(at: store.fileURL(for: item))
                    result.failed += 1
                    continue
                }
                collected.append(item)
                result.imported += 1
            } catch {
                result.failed += 1
            }
        }
        return result
    }

    /// 用 PHAssetResourceManager 把原始资源直接写到目标文件（iCloud 原图会先下载）
    private static func importAsset(_ asset: PHAsset, albumID: UUID,
                                    store: LibraryStore) async throws -> MediaItem {
        let kind: MediaKind
        switch asset.mediaType {
        case .image: kind = .image
        case .video: kind = .video
        default: throw ImportError.unsupportedType
        }
        let resources = PHAssetResource.assetResources(for: asset)
        let resource: PHAssetResource?
        if kind == .video {
            resource = resources.first { $0.type == .fullSizeVideo }
                ?? resources.first { $0.type == .video }
        } else {
            resource = resources.first { $0.type == .fullSizePhoto }
                ?? resources.first { $0.type == .photo }
        }
        guard let resource else { throw ImportError.noResource }

        let ext = fileExtension(originalName: resource.originalFilename,
                                uti: resource.uniformTypeIdentifier, kind: kind)
        let id = UUID()
        let fileName = "\(id.uuidString).\(ext)"
        let dest = store.mediaDir.appendingPathComponent(fileName)

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await writeResource(resource, to: dest, options: options)

        let probe = await MediaProbe.probe(url: dest, kind: kind)
        return MediaItem(
            id: id, albumID: albumID, fileName: fileName, kind: kind,
            originalName: resource.originalFilename,
            originalDate: asset.creationDate,
            latitude: asset.location?.coordinate.latitude,
            longitude: asset.location?.coordinate.longitude,
            duration: kind == .video ? (probe.duration ?? asset.duration) : nil,
            pixelWidth: probe.width ?? (asset.pixelWidth > 0 ? asset.pixelWidth : nil),
            pixelHeight: probe.height ?? (asset.pixelHeight > 0 ? asset.pixelHeight : nil),
            importedAt: Date())
    }

    private static func writeResource(_ resource: PHAssetResource, to dest: URL,
                                      options: PHAssetResourceRequestOptions) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(
                for: resource, toFile: dest, options: options
            ) { error in
                if let error {
                    try? FileManager.default.removeItem(at: dest) // 清掉半成品
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    /// 兜底：选择器文件拷贝到 Media/（同样不进内存）
    private static func importPickedFile(_ pickerItem: PhotosPickerItem, albumID: UUID,
                                         store: LibraryStore) async throws -> MediaItem {
        guard let picked = try await pickerItem.loadTransferable(type: PickedFile.self) else {
            throw ImportError.noResource
        }
        defer { try? FileManager.default.removeItem(at: picked.url) }
        let ext = picked.url.pathExtension.lowercased()
        guard let kind = MediaFormat.kind(forExtension: ext) else {
            throw ImportError.unsupportedType
        }
        let id = UUID()
        let fileName = "\(id.uuidString).\(ext)"
        let dest = store.mediaDir.appendingPathComponent(fileName)
        do {
            try await moveFile(from: picked.url, to: dest)
        } catch {
            try? FileManager.default.removeItem(at: dest)
            throw error
        }
        let probe = await MediaProbe.probe(url: dest, kind: kind)
        return MediaItem(
            id: id, albumID: albumID, fileName: fileName, kind: kind,
            originalName: picked.url.lastPathComponent,
            originalDate: nil, latitude: nil, longitude: nil,
            duration: probe.duration, pixelWidth: probe.width, pixelHeight: probe.height,
            importedAt: Date())
    }

    // MARK: - 从文件导入

    static func importFromFiles(urls: [URL], albumID: UUID,
                                store: LibraryStore, progress: Progress) async -> FilesResult {
        var result = FilesResult()
        var collected: [MediaItem] = []
        defer { store.addItems(collected) }
        for (index, url) in urls.enumerated() {
            progress("导入中 \(index + 1)/\(urls.count)")
            let ext = url.pathExtension.lowercased()
            guard let kind = MediaFormat.kind(forExtension: ext) else {
                result.failed += 1
                continue
            }
            let id = UUID()
            let fileName = "\(id.uuidString).\(ext)"
            let dest = store.mediaDir.appendingPathComponent(fileName)
            do {
                let meta = try await copyScopedFile(from: url, to: dest)
                let probe = await MediaProbe.probe(url: dest, kind: kind)
                var originalDate = meta.creationDate
                var latitude: Double?
                var longitude: Double?
                if kind == .image {
                    let exif = ImageMetadata.read(url: dest)
                    if let exifDate = exif.date { originalDate = exifDate }
                    latitude = exif.latitude
                    longitude = exif.longitude
                }
                guard store.album(id: albumID) != nil else {
                    try? FileManager.default.removeItem(at: dest)
                    result.failed += 1
                    continue
                }
                collected.append(MediaItem(
                    id: id, albumID: albumID, fileName: fileName, kind: kind,
                    originalName: url.lastPathComponent,
                    originalDate: originalDate, latitude: latitude, longitude: longitude,
                    duration: probe.duration, pixelWidth: probe.width, pixelHeight: probe.height,
                    importedAt: Date()))
                result.imported += 1
            } catch {
                try? FileManager.default.removeItem(at: dest)
                result.failed += 1
            }
        }
        return result
    }

    // MARK: - 导出回系统相册（原样写回 + 原始时间/位置）

    struct ExportResult {
        var exported = 0
        var exportedWithMetadata = 0
        var failed = 0
        var skippedUnsupported = 0
        var errorMessage: String?
    }

    static func exportToPhotos(items: [MediaItem], store: LibraryStore,
                               progress: Progress) async -> ExportResult {
        var result = ExportResult()
        let supported = items.filter {
            MediaFormat.photosExportableExtensions.contains($0.fileExtension)
        }
        result.skippedUnsupported = items.count - supported.count
        guard !supported.isEmpty else { return result }

        // 导出只需要「仅添加」权限；已有完整权限时这里同样返回已授权
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized else {
            result.errorMessage = "没有相册写入权限，导出不了。到系统设置里给「A Swift小样」开相册权限再试。"
            return result
        }
        // 逐项事务：一项坏不拖垮整批，成功几项报几项
        var firstError: String?
        for (index, item) in supported.enumerated() {
            progress("导出中 \(index + 1)/\(supported.count)")
            let url = store.fileURL(for: item)
            do {
                try await performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: item.kind == .video ? .video : .photo,
                                        fileURL: url, options: nil)
                    if let date = item.originalDate { request.creationDate = date }
                    if let lat = item.latitude, let lon = item.longitude {
                        request.location = CLLocation(latitude: lat, longitude: lon)
                    }
                }
                result.exported += 1
                if item.originalDate != nil || item.latitude != nil {
                    result.exportedWithMetadata += 1
                }
            } catch {
                result.failed += 1
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        if result.failed > 0 {
            result.errorMessage = "\(result.failed) 项导出失败：\(firstError ?? "未知原因")"
        }
        return result
    }

    // MARK: - 删除系统相册原图

    /// 返回 nil 表示成功；否则是给用户看的失败/取消原因
    static func deleteOriginals(identifiers: [String]) async -> String? {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            return "没有相册权限，删不了原图。原图还在系统相册里。"
        }
        let uniqueIdentifiers = Array(Set(identifiers))
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: uniqueIdentifiers, options: nil)
        guard assets.count > 0 else {
            return "在系统相册里找不到这些原图，可能已经删了。"
        }
        let missing = uniqueIdentifiers.count - assets.count
        do {
            try await performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            }
            if missing > 0 {
                return "删了 \(assets.count) 项原图，还有 \(missing) 项在系统相册里定位不到（权限有限或已被删），没删掉。"
            }
            return nil
        } catch {
            if let photosError = error as? PHPhotosError, photosError.code == .userCancelled {
                return "已取消，原图保留在系统相册。"
            }
            return "删除原图失败：\(error.localizedDescription) 原图还在系统相册里。"
        }
    }

    // MARK: - 工具

    private static func performChanges(_ changes: @escaping () -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges(changes) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? ImportError.unknown)
                }
            }
        }
    }

    private static func fileExtension(originalName: String, uti: String, kind: MediaKind) -> String {
        let fromName = (originalName as NSString).pathExtension.lowercased()
        if !fromName.isEmpty { return fromName }
        if let type = UTType(uti), let ext = type.preferredFilenameExtension {
            return ext.lowercased()
        }
        return kind == .video ? "mov" : "jpg"
    }

    /// 后台移动普通文件（临时目录与 Media 同卷，move 不占双份空间）
    private static func moveFile(from src: URL, to dest: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            do {
                try FileManager.default.moveItem(at: src, to: dest)
            } catch {
                try FileManager.default.copyItem(at: src, to: dest)
            }
        }.value
    }

    private struct ScopedCopyMeta {
        var creationDate: Date?
    }

    /// 后台拷贝安全作用域文件（文件选择器给的 URL）
    private static func copyScopedFile(from src: URL, to dest: URL) async throws -> ScopedCopyMeta {
        try await Task.detached(priority: .userInitiated) {
            let scoped = src.startAccessingSecurityScopedResource()
            defer { if scoped { src.stopAccessingSecurityScopedResource() } }
            let created = (try? src.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? nil
            try FileManager.default.copyItem(at: src, to: dest)
            return ScopedCopyMeta(creationDate: created)
        }.value
    }
}

enum ImportError: LocalizedError {
    case unsupportedType
    case noResource
    case unknown

    var errorDescription: String? {
        switch self {
        case .unsupportedType: return "不支持的媒体类型"
        case .noResource: return "找不到原始文件"
        case .unknown: return "未知错误"
        }
    }
}

/// 选择器兜底文件：只做文件拷贝，不读 Data
struct PickedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .image) { file in
            SentTransferredFile(file.url)
        } importing: { received in
            PickedFile(url: try stage(received, fallbackExt: "jpg"))
        }
        FileRepresentation(contentType: .movie) { file in
            SentTransferredFile(file.url)
        } importing: { received in
            PickedFile(url: try stage(received, fallbackExt: "mov"))
        }
    }

    private static func stage(_ received: ReceivedTransferredFile, fallbackExt: String) throws -> URL {
        let ext = received.file.pathExtension.isEmpty ? fallbackExt : received.file.pathExtension
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).\(ext.isEmpty ? "dat" : ext)")
        try FileManager.default.copyItem(at: received.file, to: dest)
        return dest
    }
}

/// 图片 EXIF/GPS 读取（文件导入补原始时间与位置；相册导入走 PHAsset，不需要）
enum ImageMetadata {
    struct Result {
        var date: Date?
        var latitude: Double?
        var longitude: Double?
    }

    static func read(url: URL) -> Result {
        var result = Result()
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return result }

        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
           let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            if let offset = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String,
               !offset.isEmpty {
                // 带拍摄时区偏移解析，异地拍的照片导出时间才不偏
                formatter.dateFormat = "yyyy:MM:dd HH:mm:ssXXX"
                result.date = formatter.date(from: text + offset)
            } else {
                formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
                result.date = formatter.date(from: text)
            }
        }
        if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any] {
            if let lat = gps[kCGImagePropertyGPSLatitude] as? Double {
                let ref = gps[kCGImagePropertyGPSLatitudeRef] as? String
                result.latitude = (ref == "S") ? -lat : lat
            }
            if let lon = gps[kCGImagePropertyGPSLongitude] as? Double {
                let ref = gps[kCGImagePropertyGPSLongitudeRef] as? String
                result.longitude = (ref == "W") ? -lon : lon
            }
        }
        return result
    }
}
