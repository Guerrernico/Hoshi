//
//  HLSDownloader.swift
//  Hoshi
//
//  Manual HLS downloader — no AVAssetDownloadURLSession. Ported from the
//  approach both Eclipse-main and Shirox-main independently arrived at
//  (neither uses Apple's native HLS offline API either): fetch the master
//  playlist, pick the highest-bandwidth variant, fetch the media playlist,
//  download each segment in order, decrypt it if the playlist declares
//  AES-128, and write it straight into one output file.
//
//  Unlike Shirox (which keeps a local .m3u8 manifest and serves it back to
//  AVPlayer through a homemade loopback HTTP proxy so byte-range requests
//  against local files work), this follows Eclipse's simpler route: segments
//  are concatenated byte-for-byte into a single flat file. Concatenated
//  MPEG-TS is itself valid TS, and concatenated fMP4 fragments (one init
//  segment followed by consecutive moof/mdat pairs) is itself a valid
//  fragmented MP4 — AVPlayer plays either directly with zero extra
//  infrastructure, which is why there's no proxy server here.
//
//  Deliberately not supported (both reference apps reject these outright
//  too rather than silently producing a broken file): byte-range playlists
//  (#EXT-X-BYTERANGE), SAMPLE-AES encryption, and multi-track audio
//  (#EXT-X-MEDIA TYPE=AUDIO referenced from a variant) — all rare in
//  practice for the module sources Hoshi targets.
//

import Foundation
import CommonCrypto

enum HLSDownloadError: LocalizedError {
    case invalidManifest
    case unsupportedByteRange
    case unsupportedSampleAES
    case noSegments
    case badResponse(Int)
    case decryptionFailed

    var errorDescription: String? {
        switch self {
        case .invalidManifest: return "Playlist HLS non valida o vuota."
        case .unsupportedByteRange: return "Playlist HLS con byte-range non supportata."
        case .unsupportedSampleAES: return "Crittografia SAMPLE-AES non supportata."
        case .noSegments: return "Nessun segmento trovato nella playlist."
        case .badResponse(let code): return "Il server ha risposto con codice \(code)."
        case .decryptionFailed: return "Decrittazione del segmento fallita."
        }
    }
}

enum HLSDownloader {
    /// A segment as parsed straight from the playlist — `keyURL` is only a
    /// reference at this point; `resolveKeys` fetches each distinct one once
    /// and turns this into a `ResolvedSegment` before any downloading starts.
    private struct ParsedSegment {
        let url: URL
        let sequence: Int
        let keyURL: URL?
        let ivOverride: Data?
    }

    private struct ResolvedSegment {
        let url: URL
        let sequence: Int
        let key: Data?
        let ivOverride: Data?
    }

    /// Downloads `url` (a master playlist, or directly a media playlist) into
    /// a single flat file at `outputURL`, calling `onProgress` with 0...1
    /// after every segment. Throws `CancellationError` if the enclosing Task
    /// is cancelled between segments.
    static func download(
        url: URL,
        headers: [String: String],
        outputURL: URL,
        onProgress: @escaping (Double) -> Void
    ) async throws {
        let session = URLSession(configuration: .default)

        var manifest = try await fetchText(url: url, headers: headers, session: session)
        var mediaPlaylistURL = url

        if manifest.contains("#EXT-X-STREAM-INF") {
            guard let variantURL = selectBestVariant(manifest: manifest, baseURL: url) else {
                throw HLSDownloadError.invalidManifest
            }
            mediaPlaylistURL = variantURL
            manifest = try await fetchText(url: variantURL, headers: headers, session: session)
        }

        guard !manifest.contains("#EXT-X-BYTERANGE") else { throw HLSDownloadError.unsupportedByteRange }
        guard !manifest.contains("METHOD=SAMPLE-AES") else { throw HLSDownloadError.unsupportedSampleAES }

        let (initSegmentURL, parsedSegments) = try parseMediaPlaylist(manifest: manifest, baseURL: mediaPlaylistURL)
        guard !parsedSegments.isEmpty else { throw HLSDownloadError.noSegments }

        let segments = try await resolveKeys(for: parsedSegments, headers: headers, session: session)

        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: outputURL)
        defer { try? handle.close() }

        if let initSegmentURL {
            let initData = try await fetchData(url: initSegmentURL, headers: headers, session: session)
            handle.write(initData)
        }

        let total = segments.count
        for (index, segment) in segments.enumerated() {
            try Task.checkCancellation()

            var segmentData = try await fetchData(url: segment.url, headers: headers, session: session)
            if let key = segment.key {
                let iv = segment.ivOverride ?? sequenceDerivedIV(sequence: segment.sequence)
                segmentData = try aes128CBCDecrypt(data: segmentData, key: key, iv: iv)
            }

            handle.write(segmentData)
            onProgress(Double(index + 1) / Double(total))
        }
    }

    /// Fetches every distinct `#EXT-X-KEY` URI referenced by `segments` once
    /// (playlists rarely rotate keys, but this stays correct even if one does)
    /// and substitutes the raw key bytes in.
    private static func resolveKeys(
        for segments: [ParsedSegment],
        headers: [String: String],
        session: URLSession
    ) async throws -> [ResolvedSegment] {
        var keyCache: [URL: Data] = [:]
        for keyURL in Set(segments.compactMap(\.keyURL)) {
            keyCache[keyURL] = try await fetchData(url: keyURL, headers: headers, session: session)
        }
        return segments.map { segment in
            ResolvedSegment(
                url: segment.url,
                sequence: segment.sequence,
                key: segment.keyURL.flatMap { keyCache[$0] },
                ivOverride: segment.ivOverride
            )
        }
    }

    // MARK: - Playlist parsing

    private static func selectBestVariant(manifest: String, baseURL: URL) -> URL? {
        var bestBandwidth = -1
        var bestURI: String?

        let lines = manifest.components(separatedBy: .newlines)
        for (index, line) in lines.enumerated() {
            guard line.hasPrefix("#EXT-X-STREAM-INF") else { continue }
            guard index + 1 < lines.count else { continue }
            let uri = lines[index + 1].trimmingCharacters(in: .whitespaces)
            guard !uri.isEmpty, !uri.hasPrefix("#") else { continue }

            let bandwidth = attributeValue(in: line, named: "BANDWIDTH").flatMap { Int($0) } ?? 0
            if bandwidth > bestBandwidth {
                bestBandwidth = bandwidth
                bestURI = uri
            }
        }

        guard let bestURI else { return nil }
        return URL(string: bestURI, relativeTo: baseURL)?.absoluteURL
    }

    private static func parseMediaPlaylist(manifest: String, baseURL: URL) throws -> (initSegment: URL?, segments: [ParsedSegment]) {
        var initSegmentURL: URL?
        var segments: [ParsedSegment] = []
        var currentKeyURL: URL?
        var currentIV: Data?
        var sequence = 0

        let lines = manifest.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("#EXT-X-MEDIA-SEQUENCE") {
                if let value = trimmed.split(separator: ":").last, let start = Int(value) {
                    sequence = start
                }
            } else if trimmed.hasPrefix("#EXT-X-MAP") {
                if let uri = attributeValue(in: trimmed, named: "URI"),
                   let url = URL(string: uri, relativeTo: baseURL)?.absoluteURL {
                    initSegmentURL = url
                }
            } else if trimmed.hasPrefix("#EXT-X-KEY") {
                if attributeValue(in: trimmed, named: "METHOD") == "NONE" {
                    currentKeyURL = nil
                    currentIV = nil
                } else if let uri = attributeValue(in: trimmed, named: "URI"),
                          let keyURL = URL(string: uri, relativeTo: baseURL)?.absoluteURL {
                    currentKeyURL = keyURL
                    currentIV = attributeValue(in: trimmed, named: "IV").map(data(fromHex:))
                }
            } else if !trimmed.isEmpty, !trimmed.hasPrefix("#") {
                guard let url = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL else { continue }
                segments.append(ParsedSegment(url: url, sequence: sequence, keyURL: currentKeyURL, ivOverride: currentIV))
                sequence += 1
            }
        }

        return (initSegmentURL, segments)
    }

    private static func attributeValue(in line: String, named name: String) -> String? {
        guard let range = line.range(of: "\(name)=") else { return nil }
        var rest = line[range.upperBound...]
        if rest.first == "\"" {
            rest = rest.dropFirst()
            guard let endQuote = rest.firstIndex(of: "\"") else { return nil }
            return String(rest[rest.startIndex..<endQuote])
        }
        let end = rest.firstIndex(of: ",") ?? rest.endIndex
        return String(rest[rest.startIndex..<end])
    }

    private static func data(fromHex hex: String) -> Data {
        var cleaned = hex
        if cleaned.hasPrefix("0x") || cleaned.hasPrefix("0X") { cleaned.removeFirst(2) }
        var data = Data()
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let next = cleaned.index(index, offsetBy: 2, limitedBy: cleaned.endIndex) ?? cleaned.endIndex
            if let byte = UInt8(cleaned[index..<next], radix: 16) { data.append(byte) }
            index = next
        }
        return data
    }

    /// Per the HLS spec: when a key has no explicit IV attribute, the IV is
    /// the segment's media sequence number, big-endian, in a 16-byte block.
    private static func sequenceDerivedIV(sequence: Int) -> Data {
        var iv = Data(repeating: 0, count: 16)
        var bigEndian = UInt64(sequence).bigEndian
        withUnsafeBytes(of: &bigEndian) { iv.replaceSubrange(8..<16, with: $0) }
        return iv
    }

    // MARK: - Networking

    private static func fetchText(url: URL, headers: [String: String], session: URLSession) async throws -> String {
        let data = try await fetchData(url: url, headers: headers, session: session)
        guard let text = String(data: data, encoding: .utf8) else { throw HLSDownloadError.invalidManifest }
        return text
    }

    private static func fetchData(url: URL, headers: [String: String], session: URLSession) async throws -> Data {
        var request = URLRequest(url: url)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw HLSDownloadError.badResponse(http.statusCode)
        }
        return data
    }

    // MARK: - AES-128-CBC

    private static func aes128CBCDecrypt(data: Data, key: Data, iv: Data) throws -> Data {
        var outLength = data.count + kCCBlockSizeAES128
        var outData = Data(count: outLength)

        let status = outData.withUnsafeMutableBytes { outBytes in
            data.withUnsafeBytes { inBytes in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES128),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress, key.count,
                            ivBytes.baseAddress,
                            inBytes.baseAddress, data.count,
                            outBytes.baseAddress, outLength,
                            &outLength
                        )
                    }
                }
            }
        }

        guard status == kCCSuccess else { throw HLSDownloadError.decryptionFailed }
        return outData.prefix(outLength)
    }
}
