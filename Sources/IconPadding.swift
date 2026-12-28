import AppKit

// MARK: - 图标留白（padding）共享模块
//
// macOS Big Sur 起的图标规范：1024×1024 画布，内容 squircle 占 824×824，
// 即四边各保留 100px（约 9.77%）透明留白。若自定义图标没有按此规范留白，
// 内容会撑满画布，导致在 Dock/Finder 中视觉上比系统图标偏大。
//
// 该模块被两处共用：
//   1. 主程序 `IconApplier`（直连设置路径）
//   2. `seticon_helper`（管理员授权路径，root 权限写入）
//
// 两者通过独立编译（helper 用 `swiftc` 单文件编译），因此本文件必须**自包含**，
// 不依赖主程序的任何类型，仅依赖 AppKit。

enum IconPadding {
    /// 若图标四边透明留白不足，则按 macOS 规范为其补上留白。
    /// - Parameter image: 原始图标
    /// - Returns: 补过留白后的图标（若已有足够留白则原样返回）
    static func ensureMacOSIconPadding(_ image: NSImage) -> NSImage {
        guard image.size.width > 0, image.size.height > 0 else { return image }
        if iconHasSufficientPadding(image) { return image }

        let size = image.size
        let paddingRatio: CGFloat = 100.0 / 1024.0
        let padX = size.width * paddingRatio
        let padY = size.height * paddingRatio
        let contentRect = NSRect(x: padX, y: padY, width: size.width - padX * 2, height: size.height - padY * 2)

        let padded = NSImage(size: size)
        padded.lockFocus()
        defer { padded.unlockFocus() }
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: size).fill()
        image.draw(in: contentRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        return padded
    }

    /// 检测图标四边是否已有足够透明留白（>90% 边缘采样点透明）。
    private static func iconHasSufficientPadding(_ image: NSImage) -> Bool {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.bitmapData else { return false }
        let width = rep.pixelsWide, height = rep.pixelsHigh
        guard width > 20, height > 20 else { return false }

        // 正确识别 alpha 通道位置：`.alphaFirst` 时在首位，否则在末位。
        // 避免硬编码 `alphaIdx = 3` 在 ARGB/BGRA 等格式下读错字节。
        let bpp = rep.bitsPerPixel / 8
        guard bpp >= 3 else { return false }
        let alphaIdx = rep.bitmapFormat.contains(.alphaFirst) ? 0 : (bpp - 1)
        let rowBytes = rep.bytesPerRow

        var transparentSamples = 0, totalSamples = 0
        for x in stride(from: 0, to: width, by: 10) {
            if data[rowBytes * 0 + x * bpp + alphaIdx] < 10 { transparentSamples += 1 }; totalSamples += 1
            if data[rowBytes * (height - 1) + x * bpp + alphaIdx] < 10 { transparentSamples += 1 }; totalSamples += 1
        }
        for y in stride(from: 0, to: height, by: 10) {
            if data[rowBytes * y + 0 * bpp + alphaIdx] < 10 { transparentSamples += 1 }; totalSamples += 1
            if data[rowBytes * y + (width - 1) * bpp + alphaIdx] < 10 { transparentSamples += 1 }; totalSamples += 1
        }
        return Double(transparentSamples) / Double(max(totalSamples, 1)) > 0.90
    }
}
