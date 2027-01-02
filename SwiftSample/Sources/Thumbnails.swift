import SwiftUI
import UIKit
import AVFoundation
import ImageIO

/// 缩略图生成与缓存：图片降采样、视频抽帧，缓存到 Library/Caches/Thumbs/<id>.jpg。
/// 生成失败返回 nil，界面显示占位，不崩。
enum Thumbnails {
    private static let maxPixel: CGFloat = 400

    /// 内存缓存带上限（64MB），滚几百项不爆内存
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    static func load(item: MediaItem, store: LibraryStore) async -> UIImage? {
        let key = item.id.uuidString as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let thumbURL = await MainActor.run { store.thumbURL(for: item) }
        if let cached = UIImage(contentsOfFile: thumbURL.path) {
            cache.setObject(cached, forKey: key, cost: cost(of: cached))
            return cached
        }
        let fileURL = await MainActor.run { store.fileURL(for: item) }
        let image: UIImage?
        switch item.kind {
        case .image:
            image = downsampledImage(url: fileURL)
        case .video:
            image = await videoFrame(url: fileURL, duration: item.duration)
        }
        if let image {
            cache.setObject(image, forKey: key, cost: cost(of: image))
            if let data = image.jpegData(compressionQuality: 0.8) {
                // 系统可能清过 Caches，写入前确保目录还在
                try? FileManager.default.createDirectory(
                    at: thumbURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try? data.write(to: thumbURL, options: [.atomic])
            }
        }
        return image
    }

    private static func cost(of image: UIImage) -> Int {
        Int(image.size.width * image.size.height * image.scale * image.scale * 4)
    }

    /// ImageIO 降采样：只解码缩略图大小，不把原图全量读进内存
    static func downsampledImage(url: URL, maxPixelSize: CGFloat = maxPixel) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private static func videoFrame(url: URL, duration: Double?) async -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        // 取靠前一帧避开黑场；时长未知就取 0.1 秒
        let seconds: Double
        if let duration, duration > 1 {
            seconds = min(1.0, duration * 0.1)
        } else {
            seconds = 0.1
        }
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        do {
            let (cgImage, _) = try await generator.image(at: time)
            return UIImage(cgImage: cgImage)
        } catch {
            // 抽帧失败（MKV 等 AVFoundation 不认识）返回 nil 显示占位，第二批 VLC 再补
            return nil
        }
    }
}

/// 方形缩略图视图：有图显示图，无图渐变+图标占位
struct ThumbView: View {
    let item: MediaItem
    @EnvironmentObject private var store: LibraryStore
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(colors: [.gray.opacity(0.5), .black.opacity(0.7)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: item.kind == .video ? "film" : "photo")
                    .font(.system(size: 26))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .clipped()
        .task(id: item.id) {
            image = await Thumbnails.load(item: item, store: store)
        }
    }
}

/// 全屏简单看图（第三批再做捏合缩放/翻页）：降采样到 2048 防大图爆内存
struct ImageViewer: View {
    let item: MediaItem
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var loaded = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !loaded {
                ProgressView().tint(.white)
            } else if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("这张图读不出来")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            VStack {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .padding(16)
                    Spacer()
                }
                Spacer()
            }
        }
        .task(id: item.id) {
            let url = store.fileURL(for: item)
            image = await Task.detached(priority: .userInitiated) {
                Thumbnails.downsampledImage(url: url, maxPixelSize: 2048)
            }.value
            loaded = true
        }
    }
}
