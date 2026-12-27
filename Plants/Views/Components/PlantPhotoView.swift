import ImageIO
import SwiftUI
import UIKit

struct PlantPhotoView: View {
    let photoData: Data?
    var cornerRadius: CGFloat = BotanicalTheme.photoRadius
    /// Longest side in pixels. Lists pass a small size so scrolling never decodes full photos.
    var maxPixels = 1024

    var body: some View {
        GeometryReader { geo in
            Group {
                if let image = photoData.flatMap({ PhotoThumbnails.image(for: $0, maxPixels: maxPixels) }) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        BotanicalTheme.tint.opacity(0.12)
                        Image(systemName: "leaf.fill")
                            .font(.system(size: min(geo.size.width, geo.size.height) * 0.32))
                            .foregroundStyle(BotanicalTheme.tint.opacity(0.7))
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .accessibilityHidden(true)
    }
}

@MainActor
private enum PhotoThumbnails {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        return cache
    }()

    static func image(for data: Data, maxPixels: Int) -> UIImage? {
        var hasher = Hasher()
        hasher.combine(data.count)
        hasher.combine(data.suffix(64))
        let key = "\(hasher.finalize())-\(maxPixels)" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let image = UIImage(cgImage: thumbnail)
        cache.setObject(image, forKey: key)
        return image
    }
}
