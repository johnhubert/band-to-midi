import Foundation

/// Little-endian reads from a run of bytes.
///
/// Reading past the end gives 0, so a cut-off record can't crash the app. Code that depends on
/// a record being complete checks `count` first.
struct Bytes {
    private let storage: [UInt8]
    private let start: Int
    let count: Int

    init(_ data: Data) {
        storage = [UInt8](data)
        start = 0
        count = storage.count
    }

    private init(storage: [UInt8], start: Int, count: Int) {
        self.storage = storage
        self.start = start
        self.count = count
    }

    /// The bytes from `offset` on, `length` at most.
    func slice(_ offset: Int, _ length: Int) -> Bytes {
        let from = min(max(offset, 0), count)
        return Bytes(storage: storage, start: start + from, count: min(max(length, 0), count - from))
    }

    subscript(offset: Int) -> Int {
        offset >= 0 && offset < count ? Int(storage[start + offset]) : 0
    }

    func u16(_ offset: Int) -> Int { self[offset] | self[offset + 1] << 8 }
    func u32(_ offset: Int) -> Int { u16(offset) | u16(offset + 2) << 16 }
    func i8(_ offset: Int) -> Int { Int(Int8(truncatingIfNeeded: self[offset])) }
    func i16(_ offset: Int) -> Int { Int(Int16(truncatingIfNeeded: u16(offset))) }
    func i32(_ offset: Int) -> Int { Int(Int32(truncatingIfNeeded: u32(offset))) }

    /// Text of `length` bytes at most, ending early at a zero byte.
    func text(_ offset: Int, _ length: Int) -> String {
        let field = slice(offset, length)
        let characters = (0..<field.count).lazy.map { UInt8(field[$0]) }.prefix { $0 != 0 }
        return String(decoding: Array(characters), as: UTF8.self)
    }

    /// Where `text` first appears.
    func offset(of text: String) -> Int? {
        let characters = Array(text.utf8)
        return (0..<max(count - characters.count + 1, 0)).first { offset in
            characters.indices.allSatisfy { self[offset + $0] == characters[$0] }
        }
    }
}
