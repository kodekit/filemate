import Foundation

/// A token that can appear in a rename pattern or a subfolder pattern.
public enum PatternToken: String, CaseIterable, Sendable {
    case name, ext, date, year, month, day, time
    case kind = "type"

    /// Also understands {kind}, the name this token had in version 1.0.
    init?(word: String) {
        let word = word.lowercased()
        self.init(rawValue: word == "kind" ? "type" : word)
    }

    public var placeholder: String { "{\(rawValue)}" }

    public var usesDate: Bool { [.date, .year, .month, .day, .time].contains(self) }

    /// Whether a pattern that may still be incomplete contains a date token.
    public static func hasDate(in pattern: String) -> Bool {
        allCases.contains { $0.usesDate && pattern.range(of: $0.placeholder, options: .caseInsensitive) != nil }
    }

    public var title: String {
        switch self {
        case .name: "Original name"
        case .ext: "Original extension"
        case .kind: "File type"
        case .date: "Date"
        case .year: "Year"
        case .month: "Month"
        case .day: "Day"
        case .time: "Time"
        }
    }
}

/// Parses and fills in patterns such as "Invoice_{year}-{month}-{day}".
public struct NamePattern: Sendable {
    enum Piece: Equatable, Sendable {
        case literal(String), token(PatternToken)
    }

    struct Values {
        var stem: String
        var ext: String
        var kind: FileKind
        var date: Date
        var calendar = Calendar.current
    }

    static let maximumNameBytes = 255
    let pieces: [Piece]

    public init(_ text: String) throws {
        var pieces: [Piece] = []
        var literal = ""
        var rest = Substring(text)
        while let character = rest.first {
            rest.removeFirst()
            if character == "}" { throw FileMateError(.invalid, "The pattern has a “}” without a “{”.") }
            guard character == "{" else { literal.append(character); continue }
            guard let close = rest.firstIndex(of: "}") else {
                throw FileMateError(.invalid, "The pattern has a “{” without a “}”.")
            }
            let word = String(rest[..<close])
            guard let token = PatternToken(word: word) else {
                throw FileMateError(.invalid, "“{\(word)}” is not a token that FileMate knows.")
            }
            if !literal.isEmpty { pieces.append(.literal(literal)); literal = "" }
            pieces.append(.token(token))
            rest = rest[rest.index(after: close)...]
        }
        if !literal.isEmpty { pieces.append(.literal(literal)) }
        self.pieces = pieces
    }

    /// Fills in the tokens in one pass, so braces inside a file name stay as they are.
    func fill(_ values: Values) -> String {
        let parts = values.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: values.date)
        func padded(_ number: Int?, _ width: Int = 2) -> String {
            let digits = String(number ?? 0)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        let year = padded(parts.year, 4), month = padded(parts.month), day = padded(parts.day)
        return pieces.map { piece in
            switch piece {
            case .literal(let text): text
            case .token(.name): values.stem
            case .token(.ext): values.ext
            case .token(.kind): values.kind.folderName
            case .token(.date): "\(year)-\(month)-\(day)"
            case .token(.year): year
            case .token(.month): month
            case .token(.day): day
            case .token(.time): "\(padded(parts.hour))-\(padded(parts.minute))-\(padded(parts.second))"
            }
        }.joined()
    }

    /// True when the pattern itself says what the extension is: it uses {ext} or ends in a plain
    /// extension such as ".pdf". Otherwise the original extension is kept.
    var setsExtension: Bool {
        if pieces.contains(.token(.ext)) { return true }
        guard case .literal(let text)? = pieces.last, let dot = text.lastIndex(of: ".") else { return false }
        // The whole pattern being ".pdf" would name a hidden file, not an extension.
        if pieces.count == 1, dot == text.startIndex { return false }
        let ext = text[text.index(after: dot)...]
        return (1...8).contains(ext.count) && ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
            && ext.contains { $0.isLetter }
    }

    /// The new file name for a rename.
    func fileName(_ values: Values) throws -> String {
        var name = fill(values).trimmingCharacters(in: .whitespacesAndNewlines)
        if !setsExtension, !values.ext.isEmpty { name += ".\(values.ext)" }
        // "{name}.{ext}" on a file without an extension should not leave a dot at the end.
        if values.ext.isEmpty, name.hasSuffix(".") { name.removeLast() }
        try Self.check(name)
        return name
    }

    /// The folders below a destination, such as ["2026", "03"].
    func folderNames(_ values: Values) throws -> [String] {
        let names = fill(values).split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        for name in names { try Self.check(name) }
        return names
    }

    /// Rejects names that could hide the file, leave the folder, or not fit on the disk.
    static func check(_ name: String) throws {
        if name.isEmpty { throw FileMateError(.invalid, "The pattern produces an empty name.") }
        if name.contains("/") || name.contains("\0") {
            throw FileMateError(.invalid, "A file name cannot contain “/”.")
        }
        if name.hasPrefix(".") { throw FileMateError(.invalid, "A name cannot start with a dot, because Finder would hide it.") }
        if name.utf8.count > maximumNameBytes { throw FileMateError(.invalid, "The new name is too long.") }
    }
}

extension NamePattern.Values {
    init(item: FileItem, dateSource: DateSource, now: Date) {
        let parts = item.nameParts
        let date = switch dateSource {
        case .now: now
        case .modified: item.modified
        case .created: item.created
        }
        self.init(stem: parts.stem, ext: parts.ext, kind: .of(name: item.name, isFolder: item.isPlainFolder), date: date)
    }
}

/// Finds a free name by adding a number: "Report.pdf", "Report 2.pdf", "Report 3.pdf".
enum FreeName {
    static func find(_ name: String, in directory: String, isPlainFolder: Bool, isTaken: (String) throws -> Bool) throws -> String {
        let first = PathTools.join(directory, name)
        if try !isTaken(first) { return first }
        let (stem, ext) = PathTools.split(name, isPlainFolder: isPlainFolder)
        for number in 2...10_000 {
            let ending = " \(number)" + (ext.isEmpty ? "" : ".\(ext)")
            var short = stem
            while short.utf8.count + ending.utf8.count > NamePattern.maximumNameBytes { short.removeLast() }
            let path = PathTools.join(directory, short + ending)
            if try !isTaken(path) { return path }
        }
        throw FileMateError(.conflict, "There is no free name for “\(name)” in \(PathTools.name(of: directory)).")
    }
}
