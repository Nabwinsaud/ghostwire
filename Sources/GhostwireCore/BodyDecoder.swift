import Compression
import Foundation

/// Decodes compressed bodies for *display only*. What goes over the wire is never changed.
public enum BodyDecoder {
    /// Returns the decoded body and a short note (e.g. "gzip"), or the original data if it can't be decoded.
    public static func decode(_ data: Data, contentEncoding: String?) -> (body: Data, note: String?) {
        guard let enc = contentEncoding?.lowercased().trimmingCharacters(in: .whitespaces), !enc.isEmpty,
              enc != "identity", !data.isEmpty else { return (data, nil) }
        let decoded: Data?
        switch enc {
        case "gzip", "x-gzip": decoded = gzipPayload(data).flatMap { inflate($0, COMPRESSION_ZLIB) }
        case "deflate": decoded = inflate(stripZlibHeader(data), COMPRESSION_ZLIB)
        case "br": decoded = inflate(data, COMPRESSION_BROTLI)
        default: decoded = nil
        }
        guard let decoded else { return (data, "\(enc) — couldn't decode, showing raw bytes") }
        return (decoded, enc)
    }

    /// Strips the gzip header (RFC 1952) leaving the raw DEFLATE stream.
    private static func gzipPayload(_ d: Data) -> Data? {
        let b = [UInt8](d.prefix(4096))
        guard b.count > 10, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { return nil }
        let flags = b[3]
        var i = 10
        if flags & 0x04 != 0, b.count > i + 1 { i += 2 + Int(b[i]) | Int(b[i + 1]) << 8 } // FEXTRA
        if flags & 0x08 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }      // FNAME
        if flags & 0x10 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }      // FCOMMENT
        if flags & 0x02 != 0 { i += 2 }                                                // FHCRC
        guard i < d.count else { return nil }
        return d.subdata(in: d.startIndex + i ..< d.endIndex)
    }

    /// "deflate" is usually zlib-wrapped (RFC 1950); Apple's ZLIB decoder wants raw DEFLATE.
    private static func stripZlibHeader(_ d: Data) -> Data {
        guard d.count > 2 else { return d }
        let b0 = d[d.startIndex], b1 = d[d.startIndex + 1]
        let isZlib = b0 & 0x0f == 8 && (UInt16(b0) << 8 | UInt16(b1)) % 31 == 0
        return isZlib ? d.subdata(in: d.startIndex + 2 ..< d.endIndex) : d
    }

    // shortcut: decoded output is capped at 64 MB to protect memory; raise if needed.
    private static let maxOutput = 64 << 20

    private static func inflate(_ input: Data, _ algorithm: compression_algorithm) -> Data? {
        var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0,
                                        src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, algorithm) == COMPRESSION_STATUS_OK else { return nil }
        defer { compression_stream_destroy(&stream) }

        var output = Data()
        let chunk = 64 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }

        return input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Data? in
            guard let base = src.bindMemory(to: UInt8.self).baseAddress else { return nil }
            stream.src_ptr = base
            stream.src_size = input.count
            while true {
                stream.dst_ptr = buffer
                stream.dst_size = chunk
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                output.append(buffer, count: chunk - stream.dst_size)
                if output.count > maxOutput { return output }
                switch status {
                case COMPRESSION_STATUS_END: return output
                case COMPRESSION_STATUS_OK: continue
                default: return output.isEmpty ? nil : output // truncated stream: show what we got
                }
            }
        }
    }
}
