import AppKit

// MARK: - 图标留白（padding）共享模块
//
// macOS Big Sur 起的图标规范：1024×1024 画布，内容 squircle 占 824×824，
// 即四边各保留 100px（约 9.77%）透明留白。若自定义图标没有按此规范留白，
// 内容会撑满画布，导致在 Dock/Finder 中视觉上比系统图标偏大。
//
// 旧实现只采样最外圈 1px 是否透明：像 NookX 这类「圆角矩形 + 4.3% 留白」
// 的图标，最外圈 100% 透明，会被误判为「已有足够留白」而跳过补白，
// 最终内容占比 91.5%（标准 80.5%），视觉上明显偏大。
// 现在改为测量真实 alpha 包围盒，并将内容归一化到 824/1024 标准比例。
//
// 该模块被两处共用：
//   1. 主程序 `IconApplier`（直连设置路径）
//   2. `seticon_helper`（管理员授权路径，root 权限写入）
//
// 两者通过独立编译（helper 用 `swiftc` 单文件编译），因此本文件必须**自包含**，
// 不依赖主程序的任何类型，仅依赖 AppKit。

enum IconPadding {
    /// macOS 图标内容占比：824 / 1024 ≈ 0.8046875
    private static let contentRatio: CGFloat = 824.0 / 1024.0
    /// 允许的留白偏差（约 ±1.5% 画布宽度）
    private static let tolerance: CGFloat = 0.015

    /// 将图标归一化为 macOS 标准留白（内容占画布 824/1024，四边各 100/1024）。
    /// - Parameter image: 原始图标
    /// - Returns: 符合 macOS 留白规范的图标；若已符合规范则原样返回
    static func ensureMacOSIconPadding(_ image: NSImage) -> NSImage {
        let sourcePixelW = image.representations.first?.pixelsWide ?? Int(image.size.width)
        let sourcePixelH = image.representations.first?.pixelsHigh ?? Int(image.size.height)
        guard sourcePixelW > 16, sourcePixelH > 16 else { return image }

        guard let bitmap = Self.rgbaBitmap(image),
              let box = Self.alphaBoundingBox(bitmap) else { return image }

        let canvas = CGFloat(max(bitmap.width, bitmap.height))
        let insetLeft = CGFloat(box.minX) / canvas
        let insetTop = CGFloat(box.minY) / canvas
        let insetRight = CGFloat(bitmap.width - 1 - box.maxX) / canvas
        let insetBottom = CGFloat(bitmap.height - 1 - box.maxY) / canvas
        let expectedInset = (1.0 - contentRatio) / 2.0

        // 四边留白均已在规范容差内且画布为正方形：无需重绘，避免重复缩放损耗。
        let inSpec = [insetLeft, insetTop, insetRight, insetBottom].allSatisfy {
            abs($0 - expectedInset) <= tolerance
        }
        if inSpec, bitmap.width == bitmap.height,
           abs(image.size.width - image.size.height) < 0.01 {
            return image
        }

        return Self.renderNormalized(bitmap: bitmap, box: box, canvasPixels: Int(canvas), fallback: image)
    }

    // MARK: - Bitmap helpers

    private struct RGBABitmap {
        let rep: NSBitmapImageRep
        let data: UnsafePointer<UInt8>
        let width: Int
        let height: Int
        let rowBytes: Int
        let bpp: Int
        let alphaIndex: Int
    }

    private struct AlphaBox {
        let minX: Int
        let minY: Int
        let maxX: Int
        let maxY: Int
    }

    /// 统一转成 8-bit RGBA 位图，避免 TIFF 的 16-bit / 灰度 / alphaFirst 等格式差异。
    private static func rgbaBitmap(_ image: NSImage) -> RGBABitmap? {
        let pixelW = max(1, image.representations.first?.pixelsWide ?? Int(image.size.width))
        let pixelH = max(1, image.representations.first?.pixelsHigh ?? Int(image.size.height))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let data = rep.bitmapData else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(
            in: NSRect(x: 0, y: 0, width: pixelW, height: pixelH),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()

        let bpp = rep.bitsPerPixel / 8
        return RGBABitmap(
            rep: rep,
            data: UnsafePointer(data),
            width: rep.pixelsWide,
            height: rep.pixelsHigh,
            rowBytes: rep.bytesPerRow,
            bpp: bpp,
            alphaIndex: rep.bitmapFormat.contains(.alphaFirst) ? 0 : (bpp - 1)
        )
    }

    /// 扫描全部像素，求出 alpha > 8 的真实内容包围盒。
    private static func alphaBoundingBox(_ bitmap: RGBABitmap) -> AlphaBox? {
        var minX = bitmap.width, minY = bitmap.height, maxX = -1, maxY = -1
        for y in 0..<bitmap.height {
            let row = y * bitmap.rowBytes
            for x in 0..<bitmap.width {
                let alpha = bitmap.data[row + x * bitmap.bpp + bitmap.alphaIndex]
                if alpha > 8 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return AlphaBox(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    /// 以内容包围盒为源，等比缩放并居中绘制到 824/1024 标准内容区域。
    private static func renderNormalized(bitmap: RGBABitmap, box: AlphaBox, canvasPixels: Int, fallback: NSImage) -> NSImage {
        let canvas = CGFloat(canvasPixels)
        let contentSide = canvas * contentRatio
        let srcW = CGFloat(box.maxX - box.minX + 1)
        let srcH = CGFloat(box.maxY - box.minY + 1)
        let scale = min(contentSide / srcW, contentSide / srcH)
        let dstW = srcW * scale
        let dstH = srcH * scale
        let dstX = (canvas - dstW) / 2
        let dstY = (canvas - dstH) / 2

        // 显式按 canvasPixels 构造位图，避免 NSImage.lockFocus() 受屏幕
        // backingScaleFactor 影响而把像素尺寸放大 2 倍。
        guard let outputRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: canvasPixels,
            pixelsHigh: canvasPixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return fallback }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: outputRep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: NSSize(width: canvas, height: canvas)).fill()

        // NSBitmapImageRep 行序为自上而下；NSImage.draw(in:from:) 的 from 矩形
        // 以左下为原点，因此需将包围盒的 Y 转换为 AppKit 坐标。
        let sourceRect = NSRect(
            x: CGFloat(box.minX),
            y: CGFloat(bitmap.height - 1 - box.maxY),
            width: srcW,
            height: srcH
        )
        let targetRect = NSRect(
            x: dstX,
            y: canvas - dstY - dstH,
            width: dstW,
            height: dstH
        )
        let sourceImage = NSImage(size: NSSize(width: bitmap.width, height: bitmap.height))
        sourceImage.addRepresentation(bitmap.rep)
        sourceImage.draw(
            in: targetRect,
            from: sourceRect,
            operation: .sourceOver,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()

        let result = NSImage(size: NSSize(width: canvas, height: canvas))
        result.addRepresentation(outputRep)
        return result
    }
}
