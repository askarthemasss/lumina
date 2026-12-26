import Foundation
import AppKit
import Darwin

struct OfficeSection: Sendable {
    var text: String
    var page: Int?
}

enum OfficeExtractionError: LocalizedError {
    case conversionFailed(String)
    case unzipFailed
    case emptyDocument
    case resourceLimit

    var errorDescription: String? {
        switch self {
        case .conversionFailed(let detail):
            "This document couldn't be read. \(detail)"
        case .unzipFailed:
            "This Office file appears to be damaged or uses an unsupported format."
        case .emptyDocument:
            "No readable text was found in this document."
        case .resourceLimit:
            "Office extraction exceeded the safe archive size, entry count, or time limit."
        }
    }
}

/// Extracts searchable text from office formats using native AppKit readers
/// where available and a small read-only unzip pass for OOXML packages.
/// Nothing is written to the source files and macros are never executed.
enum OfficeTextExtractor {
    struct ArchiveLimits: Sendable {
        var memberBytes = 32 * 1024 * 1024
        var totalBytes = 128 * 1024 * 1024
        var entries = 2_000
        var seconds: TimeInterval = 60
    }

    static func sections(url: URL, limits: ArchiveLimits = ArchiveLimits()) throws -> [OfficeSection] {
        try Task.checkCancellation()
        let archive = ArchiveReader(url: url, limits: limits)
        switch url.pathExtension.lowercased() {
        case "doc", "rtf":
            return try attributedSections(url: url)
        case "docx":
            return try docxSections(archive: archive)
        case "pptx":
            return try presentationSections(archive: archive)
        case "xlsx":
            return try spreadsheetSections(archive: archive)
        case "odt", "ods", "odp":
            return try openDocumentSections(archive: archive)
        default:
            throw OfficeExtractionError.conversionFailed("Unsupported office format.")
        }
    }

    private static func attributedSections(url: URL) throws -> [OfficeSection] {
        let type: NSAttributedString.DocumentType
        switch url.pathExtension.lowercased() {
        case "doc": type = .docFormat
        case "rtf": type = .rtf
        default: type = .plain
        }
        do {
            let attributed = try NSAttributedString(
                url: url,
                options: [.documentType: type],
                documentAttributes: nil
            )
            let text = TextChunker.normalizedWhitespace(attributed.string)
            guard !text.isEmpty else { throw OfficeExtractionError.emptyDocument }
            return [OfficeSection(text: text, page: nil)]
        } catch let error as OfficeExtractionError {
            throw error
        } catch {
            throw OfficeExtractionError.conversionFailed(error.localizedDescription)
        }
    }

    private static func docxSections(archive: ArchiveReader) throws -> [OfficeSection] {
        _ = try archive.list()
        let data = try archive.read(entry: "word/document.xml")
        let text = try XMLTextCollector.collect(
            data: data,
            captureElements: ["t"],
            breakElements: ["p", "br", "tab"]
        )
        let cleaned = TextChunker.normalizedWhitespace(text)
        guard !cleaned.isEmpty else { throw OfficeExtractionError.emptyDocument }
        return [OfficeSection(text: cleaned, page: nil)]
    }

    private static func presentationSections(archive: ArchiveReader) throws -> [OfficeSection] {
        let listing = try archive.list()
        let presentation = try archive.read(entry: "ppt/presentation.xml")
        let relationships = try archive.read(entry: "ppt/_rels/presentation.xml.rels")
        let slides = try PresentationOrder.slides(presentation: presentation, relationships: relationships)
        guard slides.allSatisfy({ path in listing.filter { $0 == path }.count == 1 }) else {
            throw OfficeExtractionError.unzipFailed
        }
        guard !slides.isEmpty else { throw OfficeExtractionError.emptyDocument }

        var sections: [OfficeSection] = []
        for (index, entry) in slides.enumerated() {
            let data = try archive.read(entry: entry)
            let text = try XMLTextCollector.collect(
                data: data,
                captureElements: ["t"],
                breakElements: ["p", "br"]
            )
            let cleaned = TextChunker.normalizedWhitespace(text)
            if !cleaned.isEmpty {
                sections.append(OfficeSection(text: cleaned, page: index + 1))
            }
        }
        guard !sections.isEmpty else { throw OfficeExtractionError.emptyDocument }
        return sections
    }

    private static func spreadsheetSections(archive: ArchiveReader) throws -> [OfficeSection] {
        let listing = try archive.list()
        var sections: [OfficeSection] = []

        var sharedStrings: [String] = []
        if listing.contains("xl/sharedStrings.xml") {
            let data = try archive.read(entry: "xl/sharedStrings.xml")
            sharedStrings = try SpreadsheetTextCollector.sharedStrings(data: data, limit: archive.limits.memberBytes)
        }
        var remainingTextBytes = archive.limits.totalBytes

        let sheets = listing
            .filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
            .sorted { lhs, rhs in
                sheetNumber(from: lhs) < sheetNumber(from: rhs)
            }
        for (index, entry) in sheets.enumerated() {
            let data = try archive.read(entry: entry)
            let text = try SpreadsheetTextCollector.worksheet(
                data: data, sharedStrings: sharedStrings,
                limit: min(archive.limits.memberBytes, remainingTextBytes)
            )
            remainingTextBytes -= text.utf8.count
            let cleaned = TextChunker.normalizedWhitespace(text)
            if !cleaned.isEmpty {
                sections.append(OfficeSection(text: cleaned, page: index + 1))
            }
        }
        guard !sections.isEmpty else { throw OfficeExtractionError.emptyDocument }
        return sections
    }

    private static func openDocumentSections(archive: ArchiveReader) throws -> [OfficeSection] {
        _ = try archive.list()
        let data = try archive.read(entry: "content.xml")
        let text = try XMLTextCollector.collect(
            data: data, captureElements: ["p", "h"], breakElements: ["p", "h", "tab", "line-break"]
        )
        let cleaned = TextChunker.normalizedWhitespace(text)
        guard !cleaned.isEmpty else { throw OfficeExtractionError.emptyDocument }
        return [OfficeSection(text: cleaned, page: nil)]
    }

    // MARK: Zip helpers

    private final class ArchiveReader {
        let url: URL
        let limits: ArchiveLimits
        let deadline: ContinuousClock.Instant
        var consumed = 0
        var listed: Set<String> = []

        init(url: URL, limits: ArchiveLimits) {
            self.url = url
            self.limits = limits
            self.deadline = ContinuousClock.now.advanced(by: .seconds(limits.seconds))
        }

        func check() throws {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw OfficeExtractionError.resourceLimit }
        }

        func list() throws -> [String] {
            let data = try run(arguments: ["-Z1", url.path])
            guard let output = String(data: data, encoding: .utf8) else { throw OfficeExtractionError.unzipFailed }
            let entries = output.split(whereSeparator: \.isNewline).map(String.init)
            guard entries.count <= limits.entries else { throw OfficeExtractionError.resourceLimit }
            listed = Set(entries)
            guard listed.count == entries.count else { throw OfficeExtractionError.unzipFailed }
            return entries
        }

        func read(entry: String) throws -> Data {
            // unzip -p treats its argument as a pattern; only exact, listed
            // names without pattern characters are accepted.
            guard listed.contains(entry), !entry.hasPrefix("-"),
                  !entry.contains(where: { $0.isNewline || "\\*?[]".contains($0) }) else {
                throw OfficeExtractionError.unzipFailed
            }
            return try run(arguments: ["-p", url.path, entry])
        }

        private func run(arguments: [String]) throws -> Data {
            try check()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            process.arguments = arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { throw OfficeExtractionError.unzipFailed }
            defer {
                if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }
                process.waitUntilExit()
                try? output.fileHandleForReading.close()
            }
            let fd = output.fileHandleForReading.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) >= 0 else {
                throw OfficeExtractionError.unzipFailed
            }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 16_384)
            while true {
                try check()
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = poll(&descriptor, 1, 100)
                if ready == 0 { continue }
                if ready < 0 {
                    if errno == EINTR { continue }
                    throw OfficeExtractionError.unzipFailed
                }
                let count = buffer.withUnsafeMutableBytes { raw in
                    Darwin.read(fd, raw.baseAddress, raw.count)
                }
                if count == 0 { break }
                if count < 0 {
                    if errno == EAGAIN || errno == EINTR { continue }
                    throw OfficeExtractionError.unzipFailed
                }
                guard count <= limits.memberBytes - data.count,
                      count <= limits.totalBytes - consumed else {
                    throw OfficeExtractionError.resourceLimit
                }
                data.append(contentsOf: buffer.prefix(count))
                consumed += count
            }
            while process.isRunning {
                try check()
                Thread.sleep(forTimeInterval: 0.01)
            }
            process.waitUntilExit()
            try check()
            guard process.terminationStatus == 0, !data.isEmpty else { throw OfficeExtractionError.unzipFailed }
            return data
        }
    }

    private static func sheetNumber(from path: String) -> Int {
        Int(path.split(separator: "/").last?
            .replacingOccurrences(of: "sheet", with: "")
            .replacingOccurrences(of: ".xml", with: "") ?? "") ?? 0
    }


}

// Parse ordering from actual presentation relationships instead of ZIP names.
private final class PresentationOrder: NSObject, XMLParserDelegate {
    private var ids: [String] = []
    private var relationships: [String: String] = [:]
    private var inSlideList = false
    private var invalid = false
    private var prefixes: [String: String] = [:]

    private static let relationshipNamespaces = [
        "http://schemas.openxmlformats.org/officeDocument/2006/relationships",
        "http://purl.oclc.org/ooxml/officeDocument/relationships"
    ]

    static func slides(presentation: Data, relationships: Data) throws -> [String] {
        let order = PresentationOrder()
        for data in [presentation, relationships] {
            let parser = XMLParser(data: data)
            parser.shouldProcessNamespaces = true
            parser.shouldReportNamespacePrefixes = true
            parser.shouldResolveExternalEntities = false
            parser.delegate = order
            let parsed = parser.parse()
            try Task.checkCancellation()
            guard parsed, !order.invalid else { throw OfficeExtractionError.unzipFailed }
        }
        try Task.checkCancellation()
        return try order.ids.map { id in
            guard let path = order.relationships[id] else { throw OfficeExtractionError.unzipFailed }
            return path
        }
    }

    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
        prefixes[prefix] = namespaceURI
    }

    func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) {
        prefixes.removeValue(forKey: prefix)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String]) {
        if Task.isCancelled { parser.abortParsing(); return }
        if elementName == "sldIdLst" { inSlideList = true }
        if elementName == "sldId", inSlideList {
            let matches = attributeDict.filter { key, _ in
                let parts = key.split(separator: ":")
                return parts.count == 2 && parts[1] == "id"
                    && Self.relationshipNamespaces.contains(prefixes[String(parts[0])] ?? "")
            }
            guard matches.count == 1, let id = matches.first?.value, !id.isEmpty else {
                invalid = true
                parser.abortParsing()
                return
            }
            ids.append(id)
        }
        if elementName == "Relationship", let type = attributeDict["Type"],
           Self.relationshipNamespaces.contains(where: { type == $0 + "/slide" }) {
            guard attributeDict["TargetMode"] == nil || attributeDict["TargetMode"] == "Internal",
                  let id = attributeDict["Id"], !id.isEmpty, relationships[id] == nil,
                  let target = attributeDict["Target"], let path = Self.slidePath(target) else {
                invalid = true
                parser.abortParsing()
                return
            }
            relationships[id] = path
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "sldIdLst" { inSlideList = false }
    }

    private static func slidePath(_ target: String) -> String? {
        guard let decoded = target.removingPercentEncoding,
              !decoded.contains(where: { $0.isNewline || "\\:*?[]#%".contains($0) }) else { return nil }
        let components = decoded.hasPrefix("/") ? decoded.split(separator: "/") : (["ppt"] + decoded.split(separator: "/"))
        var path: [Substring] = []
        for component in components {
            if component == "." { continue }
            if component == ".." {
                guard !path.isEmpty else { return nil }
                path.removeLast()
            } else { path.append(component) }
        }
        guard path.count >= 3, path[0] == "ppt", path[1] == "slides",
              path.last?.hasSuffix(".xml") == true else { return nil }
        return path.joined(separator: "/")
    }
}

// Spreadsheet shared strings are indexed by position (including empty entries).
// Resolve a reference in its original cell instead of indexing the table separately.
private final class SpreadsheetTextCollector: NSObject, XMLParserDelegate {
    private let tableMode: Bool
    private let strings: [String]
    private let limit: Int
    private var usedBytes = 0
    private var failure: OfficeExtractionError?
    private var entries: [String] = []
    private var rows: [String] = []
    private var row: [String] = []
    private var cellReference = ""
    private var cellType = ""
    private var cellText = ""
    private var valueSeen = false
    private var insideItem = false
    private var insideCell = false
    private var captureText = false
    private var phoneticDepth = 0

    private init(tableMode: Bool, strings: [String], limit: Int) {
        self.tableMode = tableMode
        self.strings = strings
        self.limit = limit
    }

    static func sharedStrings(data: Data, limit: Int) throws -> [String] {
        let reader = SpreadsheetTextCollector(tableMode: true, strings: [], limit: limit)
        try reader.parse(data)
        return reader.entries
    }

    static func worksheet(data: Data, sharedStrings: [String], limit: Int) throws -> String {
        let reader = SpreadsheetTextCollector(tableMode: false, strings: sharedStrings, limit: limit)
        try reader.parse(data)
        return reader.rows.joined(separator: "\n")
    }

    private func parse(_ data: Data) throws {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        let parsed = parser.parse()
        try Task.checkCancellation()
        if let failure { throw failure }
        guard parsed else { throw OfficeExtractionError.unzipFailed }
    }

    private func fail(_ error: OfficeExtractionError, parser: XMLParser) {
        failure = error
        parser.abortParsing()
    }

    private func reserve(_ bytes: Int, parser: XMLParser) -> Bool {
        guard bytes <= limit - usedBytes else {
            fail(.resourceLimit, parser: parser)
            return false
        }
        usedBytes += bytes
        return true
    }

    func parser(_ parser: XMLParser, didStartElement name: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes: [String: String]) {
        if Task.isCancelled { parser.abortParsing(); return }
        if name == "rPh" { phoneticDepth += 1 }
        if tableMode {
            if name == "si" {
                insideItem = true
                cellText = ""
            }
            if name == "t", insideItem, phoneticDepth == 0 { captureText = true }
        } else {
            if name == "row" { row = [] }
            if name == "c" {
                insideCell = true
                cellType = attributes["t"] ?? "n"
                cellReference = attributes["r"] ?? ""
                cellText = ""
                valueSeen = false
            }
            if insideCell, phoneticDepth == 0,
               name == "v" || (name == "t" && cellType == "inlineStr") {
                captureText = true
                valueSeen = true
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters value: String) {
        if Task.isCancelled { parser.abortParsing(); return }
        if captureText, phoneticDepth == 0, reserve(value.utf8.count, parser: parser) {
            cellText += value
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        if name == "rPh" { phoneticDepth = max(0, phoneticDepth - 1) }
        if name == "t" || name == "v" { captureText = false }
        if tableMode {
            if name == "si", insideItem {
                // Count even empty entries to bound metadata allocation.
                guard reserve(1, parser: parser) else { return }
                entries.append(cellText)
                insideItem = false
            }
            return
        }
        if name == "c", insideCell {
            insideCell = false
            guard valueSeen else { return }
            let value: String
            switch cellType {
            case "s":
                guard let index = Int(cellText.trimmingCharacters(in: .whitespacesAndNewlines)),
                      strings.indices.contains(index) else {
                    fail(.unzipFailed, parser: parser)
                    return
                }
                value = strings[index]
            case "b":
                value = cellText == "1" ? "TRUE" : (cellText == "0" ? "FALSE" : cellText)
            default:
                value = cellText
            }
            // Check before copying/normalizing a referenced string: large strings
            // may be reused by many cells even in a small compressed worksheet.
            guard reserve(value.utf8.count + cellReference.utf8.count + 5, parser: parser) else { return }
            let clean = value.replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
            let prefix = cellReference.isEmpty ? "" : cellReference + ": "
            row.append(prefix + clean)
        }
        if name == "row", !row.isEmpty {
            rows.append(row.joined(separator: " | "))
            row.removeAll(keepingCapacity: true)
        }
    }
}

// MARK: - XML text collector

private final class XMLTextCollector: NSObject, XMLParserDelegate {
    private let captureElements: Set<String>
    private let breakElements: Set<String>
    private var depth = 0
    private var captureDepth: Int?
    private var pieces: [String] = []
    private var emittedBytes = 0
    private var exceededLimit = false
    private let maximumBytes: Int

    private init(captureElements: Set<String>, breakElements: Set<String>, maximumBytes: Int) {
        self.captureElements = captureElements
        self.breakElements = breakElements
        self.maximumBytes = maximumBytes
    }

    static func collect(data: Data, captureElements: Set<String>, breakElements: Set<String>) throws -> String {
        let collector = XMLTextCollector(captureElements: captureElements, breakElements: breakElements,
            maximumBytes: min(32 * 1024 * 1024, data.count * 2))
        let parser = XMLParser(data: data)
        parser.delegate = collector
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        let parsed = parser.parse()
        try Task.checkCancellation()
        guard !collector.exceededLimit else { throw OfficeExtractionError.resourceLimit }
        guard parsed else { throw OfficeExtractionError.unzipFailed }
        return collector.pieces.joined()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if Task.isCancelled { parser.abortParsing(); return }
        depth += 1
        if captureDepth == nil, captureElements.contains(elementName) {
            captureDepth = depth
        }
        // OpenDocument stores repeated spaces as explicit text:s elements.
        if captureDepth != nil, elementName == "s",
           namespaceURI == "urn:oasis:names:tc:opendocument:xmlns:text:1.0" {
            let rawCount = attributeDict.first(where: { $0.key == "c" || $0.key.hasSuffix(":c") })?.value
            let count = rawCount.flatMap(Int.init) ?? 1
            guard count > 0, count <= maximumBytes - emittedBytes else {
                exceededLimit = true
                parser.abortParsing()
                return
            }
            append(String(repeating: " ", count: count), parser: parser)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if Task.isCancelled { parser.abortParsing(); return }
        if captureDepth != nil { append(string, parser: parser) }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if captureDepth == depth { captureDepth = nil }
        if breakElements.contains(elementName) {
            append(elementName == "tab" ? "\t" : "\n", parser: parser)
        }
        depth -= 1
    }

    private func append(_ text: String, parser: XMLParser) {
        guard text.utf8.count <= maximumBytes - emittedBytes else {
            exceededLimit = true
            parser.abortParsing()
            return
        }
        pieces.append(text)
        emittedBytes += text.utf8.count
    }

}
