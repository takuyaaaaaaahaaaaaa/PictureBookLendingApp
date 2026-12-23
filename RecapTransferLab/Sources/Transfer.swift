import CryptoKit
import Foundation

struct SampleBook: Codable, Equatable, Identifiable {
    let id: Int
    let day: Int
    let cover: Data
    var repeatDays: [Int]? = nil
    var title: String? = nil
    // Only the lead cover carries these optional fields inside the encrypted payload.
    var recapYear: Int? = nil
    var recipientName: String? = nil
    var latestBookID: Int? = nil
    var ranking: [RankedBook]? = nil
}

// Only a local shelf number or a standalone cover is shared, never the readers or their counts.
struct RankedBook: Codable, Equatable {
    let rank: Int
    var shelfID: Int?
    var title: String?
    var cover: Data?
}

enum TransferError: Error {
    case malformed
    case tooLarge
}

/// The QR is a short-lived bearer credential. Only its derived service UUID is advertised.
struct Ticket {
    static let maxBooks = 100
    private static let prefix = "ehon-transfer:1:"
    // The HTTPS request only fetches the common page. Never put the key in the query.
    static let landingPage = "https://takuyaaaaaaahaaaaaa.github.io/PictureBookLendingApp/recap/"
    static let clipPage = "https://appclip.apple.com/id?p=AmazingComingTommy.PictureBookLendingAdmin.Clip"
    private static let invocation = landingPage + "#"
    private let key: SymmetricKey

    init() {
        key = SymmetricKey(size: .bits256)
    }

    init?(invocationURL: URL) {
        let value = invocationURL.absoluteString
        guard let base = [Self.invocation, Self.clipPage + "#"].first(where: { value.hasPrefix($0) }) else { return nil }
        self.init(qr: String(value.dropFirst(base.count)))
    }

    var invocationString: String { Self.invocation + qr }

    init?(qr: String) {
        guard qr.hasPrefix(Self.prefix),
            let data = Data(base64Encoded: String(qr.dropFirst(Self.prefix.count))),
            data.count == 32
        else { return nil }
        key = SymmetricKey(data: data)
    }

    var qr: String { Self.prefix + key.withUnsafeBytes { Data($0).base64EncodedString() } }

    private func mac(_ message: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: message, using: key))
    }

    var service: UUID {
        mac(Data("service".utf8)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    var request: Data { mac(Data("start:2".utf8)) }

    func receipt(for bytes: Data) -> Data {
        mac(Data("received".utf8) + SHA256.hash(data: bytes))
    }

    func seal(_ books: [SampleBook]) throws -> Data {
        guard (1...Ticket.maxBooks).contains(books.count), Set(books.map(\.id)).count == books.count else {
            throw TransferError.malformed
        }
        var stream = Data()
        for part in BookBatch.make(books) {
            let clear = try JSONEncoder().encode(part)
            guard let box = try AES.GCM.seal(clear, using: key).combined,
                  stream.count + 4 + box.count <= TransferBuffer.limit else { throw TransferError.tooLarge }
            stream.append(contentsOf: withUnsafeBytes(of: UInt32(box.count).bigEndian) { Array($0) })
            stream.append(box)
        }
        return stream
    }

    fileprivate func decrypt(_ bytes: Data) throws -> BookBatch {
        let clear = try AES.GCM.open(AES.GCM.SealedBox(combined: bytes), using: key)
        return try JSONDecoder().decode(BookBatch.self, from: clear)
    }

    func open(_ data: Data) throws -> [SampleBook] {
        var decoder = BookStream()
        while try decoder.next(data, totalBytes: data.count, ticket: self) != nil {}
        return try decoder.complete()
    }
}

struct BookBatch: Codable {
    let total: Int
    let offset: Int
    let indices: [Int]
    let books: [SampleBook]

    // Both callers supply books in first-loan order, including ties.
    static func featuredIndices(_ counts: [Int]) -> [Int] {
        Array(counts.indices.sorted { counts[$0] > counts[$1] }.prefix(3))
    }

    static func make(_ books: [SampleBook]) -> [BookBatch] {
        // Preserve borrowing order independently of transmission priority.
        let shelf = books.sorted { $0.day < $1.day }
        let top = featuredIndices(shelf.map { 1 + ($0.repeatDays?.count ?? 0) })
        let order = top + shelf.indices.filter { !top.contains($0) }
        var result: [BookBatch] = []
        var offset = 0
        while offset < order.count {
            let indices = Array(order.dropFirst(offset).prefix(offset == 0 ? 3 : 6))
            let part = BookBatch(total: books.count, offset: offset, indices: indices, books: indices.map { shelf[$0] })
            result.append(part)
            offset += indices.count
        }
        return result
    }
}

struct BookStream {
    private var cursor = 0
    private var slots: [SampleBook?] = []
    private var ids = Set<Int>()
    private var finished = false

    // The transport header is untrusted. Only authenticated batches can advance the story.
    mutating func next(_ bytes: Data, totalBytes: Int, ticket: Ticket) throws -> BookBatch? {
        guard bytes.count >= cursor + 4 else { return nil }
        let length = bytes[cursor..<(cursor + 4)].reduce(0) { $0 * 256 + Int($1) }
        let end = cursor + 4 + length
        guard length >= 28, end <= totalBytes, totalBytes <= TransferBuffer.limit else {
            throw TransferError.malformed
        }
        guard bytes.count >= end else { return nil }
        let part = try ticket.decrypt(bytes.subdata(in: (cursor + 4)..<end))
        guard (1...Ticket.maxBooks).contains(part.total), part.offset == ids.count,
              part.books.count == min(cursor == 0 ? 3 : 6, part.total - part.offset),
              part.indices.count == part.books.count,
              (end == totalBytes) == (part.offset + part.books.count == part.total)
        else { throw TransferError.malformed }
        if cursor == 0 { slots = Array(repeating: nil, count: part.total) }
        guard slots.count == part.total else { throw TransferError.malformed }
        for (index, book) in zip(part.indices, part.books) {
            guard slots.indices.contains(index), slots[index] == nil, ids.insert(book.id).inserted,
                  (1...366).contains(book.day), (book.repeatDays ?? []).allSatisfy((1...366).contains),
                  !book.cover.isEmpty else { throw TransferError.malformed }
            slots[index] = book
        }
        cursor = end
        finished = end == totalBytes
        return part
    }

    func complete() throws -> [SampleBook] {
        guard finished else { throw TransferError.malformed }
        return slots.compactMap { $0 }
    }
}

/// Each notification carries the total encrypted byte count and the byte offset, big endian.
struct TransferBuffer {
    static let limit = 4 * 1024 * 1024
    static let header = 8
    private(set) var bytes = Data()
    private(set) var total = 0

    static func packet(_ data: Data, offset: Int, mtu: Int) throws -> Data {
        guard mtu > header, offset >= 0, offset < data.count, data.count <= limit else {
            throw TransferError.malformed
        }
        let end = min(data.count, offset + mtu - header)
        var frame = [UInt32(data.count).bigEndian, UInt32(offset).bigEndian].withUnsafeBytes {
            Data($0)
        }
        frame.append(data[offset..<end])
        return frame
    }

    mutating func append(_ frame: Data) throws {
        guard frame.count > Self.header else { throw TransferError.malformed }
        let length = frame.prefix(4).reduce(0) { $0 * 256 + Int($1) }
        let offset = frame.dropFirst(4).prefix(4).reduce(0) { $0 * 256 + Int($1) }
        guard length <= Self.limit, total == 0 || length == total,
            offset == bytes.count, offset + frame.count - Self.header <= length
        else {
            throw TransferError.malformed
        }
        total = length
        bytes.append(frame.dropFirst(Self.header))
    }
}

/// A fixed admission window. Each authenticated reader has an independent transfer deadline.
struct SharingWindow<Peer> {
    struct Reader {
        let id: UUID
        let peer: Peer
        let deadline: ContinuousClock.Instant
        var offset = 0
    }

    private(set) var closes: ContinuousClock.Instant?
    private(set) var readers: [Reader] = []
    private(set) var completed = 0

    var nextDeadline: ContinuousClock.Instant? {
        readers.reduce(closes) { next, reader in
            min(next ?? reader.deadline, reader.deadline)
        }
    }

    mutating func open(at now: ContinuousClock.Instant) {
        closes = now + .seconds(120)
    }

    mutating func admit(_ peer: Peer, id: UUID, at now: ContinuousClock.Instant) -> Bool {
        guard let closes, now < closes, !readers.contains(where: { $0.id == id }) else { return false }
        readers.append(Reader(id: id, peer: peer, deadline: now + .seconds(120)))
        return true
    }

    mutating func expire(at now: ContinuousClock.Instant) {
        if let closes, now >= closes { self.closes = nil }
        readers.removeAll { $0.deadline <= now }
    }

    mutating func disconnect(_ id: UUID) {
        readers.removeAll { $0.id == id }
    }

    mutating func acknowledge(_ id: UUID, length: Int) -> Bool {
        guard readers.contains(where: { $0.id == id && $0.offset == length }) else { return false }
        disconnect(id)
        completed += 1
        return true
    }

    // Rotate after every accepted packet so a full Bluetooth queue never skips a reader.
    mutating func pump(_ data: Data, mtu: (Peer) -> Int, send: (Peer, Data) throws -> Bool) rethrows {
        while let index = readers.firstIndex(where: { $0.offset < data.count }) {
            var reader = readers[index]
            guard let packet = try? TransferBuffer.packet(data, offset: reader.offset, mtu: mtu(reader.peer)) else {
                readers.remove(at: index)
                continue
            }
            guard try send(reader.peer, packet) else { return }
            reader.offset += packet.count - TransferBuffer.header
            readers.remove(at: index)
            readers.append(reader)
        }
    }
}
