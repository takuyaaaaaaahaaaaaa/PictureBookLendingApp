#if os(iOS)
    import ImageIO
    import PictureBookLendingUI
    import PictureBookLendingDomain
    import PictureBookLendingInfrastructure
    import UIKit

    /// 送信時には外部へ問い合わせず、この端末の画像だけを使う。
    enum RecapBooks {
        static func prepare(_ recap: AnnualRecap, catalog: [UUID: Book], name: String?) async throws
            -> [SampleBook]
        {
            let featured = BookBatch.featuredIndices(recap.entries.map { $0.days.count })
            var output: [SampleBook] = []
            for (index, entry) in recap.entries.enumerated() {
                try Task.checkCancellation()
                let book = catalog[entry.bookID]
                let title = book?.title ?? "えほん"
                let pixels = featured.contains(index) ? 320 : 96
                let image = await cover(book, pixels: pixels)
                let data = autoreleasepool {
                    (image?.jpegData(compressionQuality: 0.68))
                        ?? placeholder(title, pixels: pixels)
                }
                guard let data else { throw TransferError.malformed }
                let repeats = Array(entry.days.dropFirst())
                var item = SampleBook(
                    id: index + 1, day: entry.days[0], cover: data,
                    repeatDays: repeats.isEmpty ? nil : repeats, title: title)
                if index == featured.first {
                    item.recapYear = recap.year
                    item.recipientName = name
                    item.latestBookID = recap.entries.firstIndex {
                        $0.bookID == recap.latestBookID
                    }.map { $0 + 1 }
                }
                output.append(item)
            }
            return output
        }

        private static func cover(_ book: Book?, pixels: Int) async -> UIImage? {
            guard let book else { return nil }
            if let file = book.localImageFileName, !file.contains("/"),
                let source = CGImageSourceCreateWithURL(
                    ImageStorageUtility.imageURL(for: file) as CFURL, nil),
                let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: pixels,
                    ] as CFDictionary)
            {
                return UIImage(cgImage: thumbnail)
            }
            return await ExternalBookCoverCache.thumbnail(
                for: [book.thumbnail, book.smallThumbnail].compactMap { $0 }, maxPixels: pixels)
        }

        private static func placeholder(_ title: String, pixels: Int) -> Data? {
            let w = CGFloat(pixels) * 0.8
            let size = CGSize(width: w, height: CGFloat(pixels))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            return UIGraphicsImageRenderer(size: size, format: format).jpegData(
                withCompressionQuality: 0.8
            ) { context in
                UIColor(red: 0.10, green: 0.28, blue: 0.25, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                style.lineBreakMode = .byTruncatingTail
                (title as NSString).draw(
                    in: CGRect(x: w * 0.08, y: w * 0.23, width: w * 0.84, height: w * 0.8),
                    withAttributes: [
                        .font: UIFont.boldSystemFont(ofSize: w * 0.13),
                        .foregroundColor: UIColor.white, .paragraphStyle: style,
                    ])
            }
        }
    }
#endif
