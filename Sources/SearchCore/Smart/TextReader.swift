import Foundation
#if canImport(PDFKit)
import PDFKit
#endif
#if canImport(AppKit)
import AppKit
#endif

/// Reads the start of a file's text, for content search. Nil when the file has no text this can read.
public protocol TextReading {
    func text(at path: String, maxCharacters: Int) -> String?
}

/// Reads PDF, Word, RTF and OpenDocument files with what macOS ships, and any other file without zero bytes as UTF-8 text.
/// Only the start of each file is read: a file's first pages almost always say what it is, and it keeps search quick.
public struct FileTextReader: TextReading {
    /// Bigger files are skipped. Reading even the start of a huge PDF can take seconds.
    public var maxFileBytes: Int

    public init(maxFileBytes: Int = 50_000_000) {
        self.maxFileBytes = maxFileBytes
    }

    public func text(at path: String, maxCharacters: Int) -> String? {
        guard maxCharacters > 0,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int, size <= maxFileBytes
        else { return nil }
        // Like the crawl: a file that is only in iCloud fails to read instead of downloading.
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)

        let url = URL(fileURLWithPath: path)
        let kind = url.pathExtension.lowercased()
        let text: String?
        if kind == "pdf" {
            text = readPDF(url, maxCharacters: maxCharacters)
        } else if Self.richTextKinds.contains(kind) {
            text = readRichText(url, kind: kind)
        } else if Self.binaryKinds.contains(kind) {
            text = nil
        } else {
            text = readPlainText(url, maxCharacters: maxCharacters)
        }
        guard let text, !text.isEmpty else { return nil }
        return String(text.prefix(maxCharacters))
    }

    /// Kinds known to hold no text, so they are not opened at all. Other binary files are caught by their zero bytes.
    static let binaryKinds: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "heif", "tif", "tiff", "bmp", "webp", "ico", "icns", "psd",
        "mov", "mp4", "m4v", "avi", "mkv", "mp3", "m4a", "wav", "aac", "flac",
        "zip", "gz", "tgz", "bz2", "xz", "7z", "rar", "dmg", "iso", "pkg",
        "pages", "key", "numbers", "xlsx", "pptx", "sqlite", "db", "woff", "woff2", "ttf", "otf", "dylib", "so", "a",
    ]

    /// Kinds that NSAttributedString reads. Pages, Keynote and Numbers files are not here: they hold no readable text.
    /// RTFD is not here either: it is a folder, and only regular files are read.
    static let richTextKinds: Set<String> = ["rtf", "doc", "docx", "odt"]

    /// Reads only as many bytes as the characters could need, so a 40 MB log costs the same as a short note.
    private func readPlainText(_ url: URL, maxCharacters: Int) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        // Four bytes covers any UTF-8 character. A character cut in half at the end decodes as one replacement mark.
        guard let data = try? file.read(upToCount: maxCharacters * 4) else { return nil }
        let bytes = [UInt8](data)
        // Windows often saves text as UTF-16, marked by its first two bytes. Its zero bytes do not make it binary.
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            let bigEndian = bytes[0] == 0xFE
            let units = stride(from: 2, to: bytes.count - 1, by: 2).map { i -> UInt16 in
                let (high, low) = bigEndian ? (bytes[i], bytes[i + 1]) : (bytes[i + 1], bytes[i])
                return UInt16(high) << 8 | UInt16(low)
            }
            return String(decoding: units, as: UTF16.self)
        }
        if bytes.contains(0) { return nil }  // a binary file with a text-like name
        return String(decoding: bytes, as: UTF8.self)
    }

    private func readPDF(_ url: URL, maxCharacters: Int) -> String? {
        #if canImport(PDFKit)
        guard let document = PDFDocument(url: url), !document.isLocked else { return nil }
        var text = ""
        // A scanned PDF has no text to stop the loop early, so stop after a few pages either way.
        for pageNumber in 0..<min(document.pageCount, 20) where text.count < maxCharacters {
            if let pageText = document.page(at: pageNumber)?.string {
                text += pageText + "\n"
            }
        }
        return text
        #else
        return nil
        #endif
    }

    private func readRichText(_ url: URL, kind: String) -> String? {
        #if canImport(AppKit)
        let documentTypes: [String: NSAttributedString.DocumentType] = [
            "rtf": .rtf, "doc": .docFormat, "docx": .officeOpenXML, "odt": .openDocument,
        ]
        guard let documentType = documentTypes[kind] else { return nil }
        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: documentType]
        return (try? NSAttributedString(url: url, options: options, documentAttributes: nil))?.string
        #else
        return nil
        #endif
    }
}
