import Foundation
import zlib

public enum HTTPContentDecoder {
    private static let maxDecompressedBytes = 16 * 1024 * 1024

    public static func decode(_ data: Data, contentEncoding: String?) -> Data? {
        guard !data.isEmpty, let encoding = contentEncoding?.lowercased(), !encoding.isEmpty else {
            return nil
        }
        if encoding.contains("gzip") || encoding.contains("x-gzip") {
            return decompress(data, windowBits: 47)
        }
        if encoding.contains("deflate") {
            return decompress(data, windowBits: 47) ?? decompress(data, windowBits: -15)
        }
        return nil
    }

    public static func decodedBody(_ body: HTTPBody, contentEncoding: String?) -> HTTPBody {
        guard let decoded = decode(body.data, contentEncoding: contentEncoding) else {
            return body
        }
        return HTTPBody(data: decoded, byteCount: decoded.count, isTruncated: false)
    }

    private static func decompress(_ data: Data, windowBits: Int32) -> Data? {
        guard data.count <= Int(UInt32.max) else { return nil }
        return data.withUnsafeBytes { inputBuffer -> Data? in
            guard let inputBase = inputBuffer.bindMemory(to: Bytef.self).baseAddress else {
                return nil
            }

            var stream = z_stream()
            stream.next_in = UnsafeMutablePointer(mutating: inputBase)
            stream.avail_in = uInt(data.count)

            let initStatus = inflateInit2_(
                &stream,
                windowBits,
                zlibVersion(),
                Int32(MemoryLayout<z_stream>.size)
            )
            guard initStatus == Z_OK else { return nil }
            defer { inflateEnd(&stream) }

            var output = Data()
            var chunk = [UInt8](repeating: 0, count: 32 * 1024)
            while true {
                let status = chunk.withUnsafeMutableBytes { outputBuffer -> Int32 in
                    stream.next_out = outputBuffer.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(outputBuffer.count)
                    return zlib.inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunk.count - Int(stream.avail_out)
                if produced > 0 {
                    guard output.count + produced <= maxDecompressedBytes else { return nil }
                    output.append(contentsOf: chunk.prefix(produced))
                }
                if status == Z_STREAM_END {
                    return output
                }
                if status != Z_OK {
                    return nil
                }
                if stream.avail_in == 0 && produced == 0 {
                    return nil
                }
            }
        }
    }
}
