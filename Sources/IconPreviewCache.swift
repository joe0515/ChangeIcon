import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class IconPreviewCache: ObservableObject {
    private let cache = NSCache<NSString, NSImage>()
    private let fileManager = FileManager.default

    /// 返回应用当前在磁盘上的真实图标。
    ///
    /// 应用图标不做永久缓存：`NSWorkspace.shared.icon(forFile:)` 会随 ChangeIcon
    /// 写入浅/深色图标而返回最新结果；旧实现把图标按路径永久缓存，导致：
    /// - 系统深浅色切换后，部分应用仍显示切换前的图标；
    /// - 新添加的应用在 LaunchServices 尚未注册时被缓存成蓝色文件夹图标，之后不再刷新。
    func appIcon(for appURL: URL, size: NSSize = NSSize(width: 96, height: 96)) -> NSImage {
        if fileManager.fileExists(atPath: appURL.path) {
            let workspaceIcon = NSWorkspace.shared.icon(forFile: appURL.path)
            if !Self.isFolderIcon(workspaceIcon) {
                workspaceIcon.size = size
                return workspaceIcon
            }
            // 刚安装/刚复制的 .app 可能尚未被 LaunchServices 索引，NSWorkspace
            // 此时返回通用文件夹图标；直接从包内 CFBundleIconFile 读取真实图标。
            if let bundleIcon = Self.bundleIcon(for: appURL) {
                bundleIcon.size = size
                return bundleIcon
            }
        }
        let placeholder = NSWorkspace.shared.icon(for: .applicationBundle)
        placeholder.size = size
        return placeholder
    }

    /// 兼容旧调用：应用图标不再缓存，仅通知 SwiftUI 刷新行视图。
    func invalidateAppIcon(for appURL: URL, size: NSSize = NSSize(width: 96, height: 96)) {
        objectWillChange.send()
    }

    func image(for fileURL: URL, size: NSSize = NSSize(width: 128, height: 128)) -> NSImage? {
        let modified = (try? fileManager.attributesOfItem(atPath: fileURL.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "file:\(fileURL.path):\(modified):\(size.width)x\(size.height)" as NSString
        if let image = cache.object(forKey: key) {
            return image
        }

        guard let image = NSImage(contentsOf: fileURL) else { return nil }
        image.size = size
        cache.setObject(image, forKey: key)
        return image
    }

    func removeAll() {
        cache.removeAllObjects()
        objectWillChange.send()
    }

    // MARK: - Helpers

    /// 判断 NSWorkspace 是否回退成了通用蓝色文件夹图标（LaunchServices 未注册 .app 时常见）。
    private static func isFolderIcon(_ image: NSImage) -> Bool {
        guard let pixels = thumbnailPixels(image) else { return false }
        return pixels == folderReferencePixels
    }

    private static let folderReferencePixels = thumbnailPixels(NSWorkspace.shared.icon(for: UTType.folder))

    private static func thumbnailPixels(_ image: NSImage) -> [UInt8]? {
        let side = 32
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(
            in: NSRect(origin: .zero, size: NSSize(width: side, height: side)),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.bitmapData else { return nil }
        return Array(UnsafeBufferPointer(start: data, count: rep.bytesPerRow * rep.pixelsHigh))
    }

    /// 从 .app 包内 Info.plist 指定的图标文件直接读取图标。
    private static func bundleIcon(for appURL: URL) -> NSImage? {
        guard let info = NSDictionary(contentsOf: appURL.appendingPathComponent("Contents/Info.plist")),
              let iconName = (info["CFBundleIconFile"] as? String) ?? (info["CFBundleIconName"] as? String),
              !iconName.isEmpty else { return nil }
        let resources = appURL.appendingPathComponent("Contents/Resources")
        let candidates = [
            resources.appendingPathComponent(iconName),
            resources.appendingPathComponent(iconName + ".icns"),
            resources.appendingPathComponent(iconName + ".png")
        ]
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let image = NSImage(contentsOf: url) { return image }
        }
        return nil
    }
}
