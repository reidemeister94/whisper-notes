import Foundation

/// Repairs a recording that was never closed. AVAudioFile writes a 4,096-byte header (RIFF, JUNK, fmt, FLLR, then
/// data at byte 4,088) with empty sizes and fills them in only when it closes the file, so a crash or force-quit
/// during recording leaves every sample on disk behind a header that says the file holds no audio.
enum WAVRecovery {
    /// 16 kHz mono 16-bit PCM, as the recorder and the importer write.
    private static let bytesPerSecond = 32000.0

    /// Sets the RIFF and data sizes of `url` from its length and returns its duration in seconds. Returns nil and
    /// leaves the file untouched when it is not 16 kHz mono 16-bit PCM WAV or holds no audio.
    static func repair(_ url: URL) throws -> TimeInterval? {
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        try handle.seek(toOffset: 0)
        guard length <= UInt32.max,
              let dataStart = try dataOffset(in: handle.read(upToCount: 65536) ?? Data()),
              length > dataStart
        else { return nil }
        // A trailing odd byte is half a sample: it stays as the chunk's pad byte.
        let audioBytes = (length - dataStart) & ~1
        guard audioBytes > 0 else { return nil }
        try write(UInt32(length - 8), at: 4, in: handle)
        try write(UInt32(audioBytes), at: dataStart - 4, in: handle)
        return Double(audioBytes) / bytesPerSecond
    }

    /// Where the samples start, found by walking the chunks; nil unless the fmt chunk is 16 kHz mono 16-bit PCM.
    private static func dataOffset(in header: Data) -> UInt64? {
        guard header.count >= 12, header.prefix(4) == Data("RIFF".utf8), header[8 ..< 12] == Data("WAVE".utf8)
        else { return nil }
        var offset = 12
        var isRecorderFormat = false
        while offset + 8 <= header.count {
            let id = header[offset ..< offset + 4]
            let size = Int(integer(header, at: offset + 4, bytes: 4))
            if id == Data("fmt ".utf8), offset + 24 <= header.count {
                isRecorderFormat = integer(header, at: offset + 8, bytes: 2) == 1 // PCM
                    && integer(header, at: offset + 10, bytes: 2) == 1 // mono
                    && integer(header, at: offset + 12, bytes: 4) == 16000
                    && integer(header, at: offset + 22, bytes: 2) == 16
            }
            if id == Data("data".utf8) {
                return isRecorderFormat ? UInt64(offset + 8) : nil
            }
            offset += 8 + size + size % 2
        }
        return nil
    }

    private static func integer(_ data: Data, at offset: Int, bytes: Int) -> UInt32 {
        (0 ..< bytes).reduce(0) { $0 | UInt32(data[offset + $1]) << (8 * $1) }
    }

    private static func write(_ value: UInt32, at offset: UInt64, in handle: FileHandle) throws {
        try handle.seek(toOffset: offset)
        try handle.write(contentsOf: withUnsafeBytes(of: value.littleEndian) { Data($0) })
    }
}
