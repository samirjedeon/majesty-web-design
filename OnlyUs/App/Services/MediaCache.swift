import FirebaseStorage
import SwiftUI
import UIKit

/// Downloads private files from Cloud Storage once and keeps them on disk.
enum MediaCache {
    private static let memory = NSCache<NSString, UIImage>()

    private static var directory: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func localURL(path: String, version: Int = 0) -> URL {
        let ext = (path as NSString).pathExtension
        let safe = path.replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent("v\(version)-\(safe)").appendingPathExtension(ext.isEmpty ? "bin" : ext)
    }

    /// Local file for a storage path, downloading it if needed.
    static func file(path: String, version: Int = 0) async throws -> URL {
        let url = localURL(path: path, version: version)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let data = try await Storage.storage().reference(withPath: path).data(maxSize: 12 * 1024 * 1024)
        try data.write(to: url, options: .atomic)
        return url
    }

    static func image(path: String, version: Int = 0) async -> UIImage? {
        let key = "\(version)|\(path)" as NSString
        if let hit = memory.object(forKey: key) { return hit }
        guard let url = try? await file(path: path, version: version),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        memory.setObject(image, forKey: key)
        return image
    }

    static func store(_ image: UIImage, data: Data, path: String, version: Int = 0) {
        memory.setObject(image, forKey: "\(version)|\(path)" as NSString)
        try? data.write(to: localURL(path: path, version: version), options: .atomic)
    }

    static func clear() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
    }
}

extension UIImage {
    /// JPEG no larger than `maxSide` on its longest edge.
    func jpeg(maxSide: CGFloat, quality: CGFloat = 0.82) -> (image: UIImage, data: Data)? {
        let longest = max(size.width, size.height)
        let scale = min(1, maxSide / max(longest, 1))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
        guard let data = resized.jpegData(compressionQuality: quality) else { return nil }
        return (resized, data)
    }
}

/// An image stored privately in Cloud Storage.
struct StorageImage: View {
    let path: String
    var version: Int = 0
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Palette.blush
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            }
        }
        .task(id: "\(version)|\(path)") {
            image = await MediaCache.image(path: path, version: version)
        }
    }
}

/// Round profile picture, falling back to the person's initial.
struct Avatar: View {
    let name: String
    var path: String?
    var version: Int = 0
    var size: CGFloat = 46

    var body: some View {
        ZStack {
            Circle().fill(Palette.blush)
            if let path, version > 0 {
                StorageImage(path: path, version: version).clipShape(Circle())
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(.display(size * 0.44))
                    .foregroundStyle(Palette.accent)
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Palette.card, lineWidth: 2))
        .accessibilityLabel(name)
    }
}
