import Foundation
import Kingfisher

#if os(iOS)
    import UIKit
#endif

/// 旧デフォルトキャッシュとは分け、既存ファイルを削除せず新しい期限を適用する。
public enum ExternalBookCoverCache {
    #if os(iOS)
        public static func thumbnail(for sources: [String], maxPixels: Int) async -> UIImage? {
            for key in sources {
                if let image = try? await cache.retrieveImage(
                    forKey: key, options: [.diskCacheAccessExtendingExpiration(.none)]
                ).image {
                    return await image.byPreparingThumbnail(
                        ofSize: CGSize(width: maxPixels, height: maxPixels))
                }
            }
            return nil
        }
    #endif
    private static let cache = ImageCache(name: "ExternalBookCovers-30Days-v1")

    @MainActor
    static func image(
        for url: URL?,
        cache overrideCache: ImageCache? = nil,
        expiration: StorageExpiration = .days(30)
    ) -> KFImage {
        let image = KFImage(url)
        guard let scheme = url?.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            return image
        }
        let cachedImage =
            image
            .targetCache(overrideCache ?? cache)
            .memoryCacheExpiration(.expired)
            .diskCacheExpiration(expiration)
            .diskCacheAccessExtending(.none)
        return cachedImage
    }
}
