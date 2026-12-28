import Foundation

public enum ConditionAttribute: String, Codable, CaseIterable, Sendable {
    case name, fileExtension, kind, size, dateAdded, dateCreated, dateModified, tag, itemType, source

    public var title: String {
        switch self {
        case .name: "Name"
        case .fileExtension: "Extension"
        case .kind: "File type"
        case .size: "File size"
        case .dateAdded: "Date added"
        case .dateCreated: "Date created"
        case .dateModified: "Date modified"
        case .tag: "Finder tags"
        case .itemType: "File or folder"
        case .source: "Downloaded from"
        }
    }

    /// The operators that make sense for this attribute. The first one is the default.
    public var operators: [ConditionOperator] {
        switch self {
        case .name: [.contains, .doesNotContain, .equals, .notEquals, .startsWith, .endsWith, .matches]
        case .fileExtension, .kind: [.equals, .notEquals]
        case .size: [.greaterThan, .lessThan, .between]
        case .dateAdded, .dateCreated, .dateModified: [.olderThan, .withinLast, .before, .after]
        case .tag: [.has, .hasNot]
        case .itemType: [.equals]
        case .source: [.contains, .doesNotContain]
        }
    }

    public var isDate: Bool { self == .dateAdded || self == .dateCreated || self == .dateModified }
}

public enum ConditionOperator: String, Codable, Sendable {
    case equals, notEquals, contains, doesNotContain, startsWith, endsWith, matches
    case greaterThan, lessThan, between
    case before, after, withinLast, olderThan
    case has, hasNot

    public var title: String {
        switch self {
        case .equals: "is"
        case .notEquals: "is not"
        case .contains: "contains"
        case .doesNotContain: "does not contain"
        case .startsWith: "starts with"
        case .endsWith: "ends with"
        case .matches: "matches pattern"
        case .greaterThan: "is greater than"
        case .lessThan: "is less than"
        case .between: "is between"
        case .before: "is before"
        case .after: "is after"
        case .withinLast: "is within the last"
        case .olderThan: "is older than"
        case .has: "has"
        case .hasNot: "does not have"
        }
    }
}

/// Decimal units, matching what Finder shows.
public enum SizeUnit: String, Codable, CaseIterable, Sendable {
    case kilobytes = "KB", megabytes = "MB", gigabytes = "GB"

    public var bytes: Double {
        switch self {
        case .kilobytes: 1e3
        case .megabytes: 1e6
        case .gigabytes: 1e9
        }
    }
}

public enum TimeUnit: String, Codable, CaseIterable, Sendable {
    case minutes, hours, days, weeks, months, years

    var component: Calendar.Component {
        switch self {
        case .minutes: .minute
        case .hours: .hour
        case .days: .day
        case .weeks: .weekOfYear
        case .months: .month
        case .years: .year
        }
    }
}

/// One attribute / operator / value row. Only the value fields that the attribute uses are read.
public struct Condition: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var attribute: ConditionAttribute
    public var op: ConditionOperator
    public var text: String
    public var number: Double
    public var upperNumber: Double
    public var sizeUnit: SizeUnit
    public var amount: Int
    public var timeUnit: TimeUnit
    public var date: Date
    public var kind: FileKind
    public var isFolder: Bool

    public init(
        id: UUID = UUID(), _ attribute: ConditionAttribute = .name, _ op: ConditionOperator? = nil,
        text: String = "", number: Double = 1, upperNumber: Double = 10, sizeUnit: SizeUnit = .megabytes,
        amount: Int = 30, timeUnit: TimeUnit = .days, date: Date = Date(),
        kind: FileKind = .image, isFolder: Bool = false
    ) {
        self.id = id
        self.attribute = attribute
        self.op = op ?? attribute.operators[0]
        self.text = text
        self.number = number
        self.upperNumber = upperNumber
        self.sizeUnit = sizeUnit
        self.amount = amount
        self.timeUnit = timeUnit
        self.date = date
        self.kind = kind
        self.isFolder = isFolder
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.value(.id, default: UUID())
        attribute = try c.decode(ConditionAttribute.self, forKey: .attribute)
        op = try c.decode(ConditionOperator.self, forKey: .op)
        text = try c.value(.text, default: "")
        number = try c.value(.number, default: 1)
        upperNumber = try c.value(.upperNumber, default: 10)
        sizeUnit = try c.value(.sizeUnit, default: .megabytes)
        amount = try c.value(.amount, default: 30)
        timeUnit = try c.value(.timeUnit, default: .days)
        date = try c.value(.date, default: Date())
        kind = try c.value(.kind, default: .image)
        isFolder = try c.value(.isFolder, default: false)
    }

    /// Switches the attribute and picks a valid operator for it.
    public mutating func setAttribute(_ new: ConditionAttribute) {
        attribute = new
        if !new.operators.contains(op) { op = new.operators[0] }
    }

    /// Values typed as a comma-separated list, such as "pdf, docx".
    var textValues: [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The row as a sentence, such as "Extension is pdf".
    public var summary: String {
        let value: String
        switch attribute {
        case .name, .fileExtension, .tag, .source: value = "“\(text)”"
        case .kind: value = kind.title.lowercased()
        case .itemType: value = isFolder ? "a folder" : "a file"
        case .size:
            let unit = sizeUnit.rawValue
            value = op == .between
                ? "\(number.formatted()) and \(upperNumber.formatted()) \(unit)" : "\(number.formatted()) \(unit)"
        case .dateAdded, .dateCreated, .dateModified:
            value = op == .before || op == .after
                ? date.formatted(date: .abbreviated, time: .omitted) : "\(amount) \(timeUnit.rawValue)"
        }
        return "\(attribute.title) \(op.title) \(value)"
    }
}
