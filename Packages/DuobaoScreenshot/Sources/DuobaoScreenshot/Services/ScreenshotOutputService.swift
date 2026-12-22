import AppKit
import CoreGraphics
import Foundation

public enum ScreenshotOutputError: Error, LocalizedError, Sendable {
    case pngEncodingFailed

    public var errorDescription: String? {
        switch self {
        case .pngEncodingFailed:
            return "PNG 图像编码失败。"
        }
    }
}

/// 截图输出服务：复制到剪贴板与保存为本地 PNG 文件
@MainActor
public enum ScreenshotOutputService {
    public static func copyToClipboard(_ image: CGImage) {
        let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([nsImage])
    }

    @discardableResult
    public static func saveAsPNG(
        _ image: CGImage,
        directory: String,
        prefix: String = "Duobao"
    ) throws -> URL {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw ScreenshotOutputError.pngEncodingFailed
        }

        let dirURL = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let fileName = "\(prefix)-\(formatter.string(from: Date())).png"
        let fileURL = dirURL.appendingPathComponent(fileName)

        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }
}
