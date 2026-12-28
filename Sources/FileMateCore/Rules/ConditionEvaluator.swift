import Foundation

public struct ConditionResult: Identifiable, Hashable, Sendable {
    public var condition: Condition
    public var passed: Bool
    public var id: UUID { condition.id }
}

/// Decides whether an item matches. Tags, download source and the added date cost extra reads,
/// so they are only looked up when a condition asks for them.
struct ConditionEvaluator {
    let platform: any PlatformServices
    var calendar = Calendar.current

    /// Stops at the first condition that settles the answer.
    func matches(_ rule: Rule, _ item: FileItem, now: Date) -> Bool {
        guard !rule.conditions.isEmpty else { return false }
        return switch rule.matchMode {
        case .all: rule.conditions.allSatisfy { test($0, item, now) }
        case .any: rule.conditions.contains { test($0, item, now) }
        }
    }

    /// Tests every condition, for Dry Run.
    func explain(_ rule: Rule, _ item: FileItem, now: Date) -> [ConditionResult] {
        rule.conditions.map { ConditionResult(condition: $0, passed: test($0, item, now)) }
    }

    func test(_ condition: Condition, _ item: FileItem, _ now: Date) -> Bool {
        switch condition.attribute {
        case .name: return testName(condition, item)
        case .fileExtension:
            let ext = item.nameParts.ext.lowercased()
            // "gz" also matches "tar.gz".
            let last = ext.split(separator: ".").last.map(String.init) ?? ""
            let wanted = condition.textValues.map { $0.lowercased().drop { $0 == "." || $0 == "*" } }.map(String.init)
            let found = wanted.contains(ext) || wanted.contains(last)
            return condition.op == .notEquals ? !found : found
        case .kind:
            let same = FileKind.of(name: item.name, isFolder: item.isPlainFolder) == condition.kind
            return condition.op == .notEquals ? !same : same
        case .itemType: return item.isPlainFolder == condition.isFolder
        case .size:
            let size = Double(item.isDirectory ? item.fingerprint().size : item.size)
            let a = condition.number * condition.sizeUnit.bytes, b = condition.upperNumber * condition.sizeUnit.bytes
            return switch condition.op {
            case .greaterThan: size > a
            case .lessThan: size < a
            default: size >= min(a, b) && size <= max(a, b)
            }
        case .dateModified: return testDate(condition, item.modified, now)
        case .dateCreated: return testDate(condition, item.created, now)
        case .dateAdded:
            // Some network volumes do not record it. An unknown date matches nothing.
            guard let added = platform.dateAdded(of: item.path) else { return false }
            return testDate(condition, added, now)
        case .tag:
            let tags = Set(platform.tags(at: item.path).map { $0.lowercased() })
            let found = condition.textValues.contains { tags.contains($0.lowercased()) }
            return condition.op == .hasNot ? !found : found
        case .source:
            let sources = platform.downloadSources(of: item.path)
            let found = condition.textValues.contains { value in
                sources.contains { $0.range(of: value, options: .caseInsensitive) != nil }
            }
            return condition.op == .doesNotContain ? !found : found
        }
    }

    /// Accepts the name with or without its extension, whichever the user typed.
    private func testName(_ condition: Condition, _ item: FileItem) -> Bool {
        let full = item.name, stem = item.nameParts.stem
        let text = condition.text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return false }
        func has(_ options: String.CompareOptions) -> Bool {
            [stem, full].contains { $0.range(of: text, options: options.union(.caseInsensitive)) != nil }
        }
        switch condition.op {
        case .contains: return has([])
        case .doesNotContain: return !has([])
        case .startsWith: return has(.anchored)
        case .endsWith: return has([.anchored, .backwards])
        case .matches: return condition.textValues.contains { Wildcard.matches(full, pattern: $0) }
        case .equals, .notEquals:
            let same = [stem, full].contains { $0.compare(text, options: .caseInsensitive) == .orderedSame }
            return condition.op == .equals ? same : !same
        default: return false
        }
    }

    private func testDate(_ condition: Condition, _ date: Date, _ now: Date) -> Bool {
        switch condition.op {
        case .before: return date < calendar.startOfDay(for: condition.date)
        case .after:
            // "After 3 March" starts on 4 March.
            guard let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: condition.date)) else { return false }
            return date >= next
        default:
            guard let limit = calendar.date(byAdding: condition.timeUnit.component, value: -condition.amount, to: now) else { return false }
            return condition.op == .olderThan ? date < limit : date >= limit
        }
    }
}

/// "*" stands for any text and "?" for one character. Runs in at most name × pattern steps, so
/// no pattern can hang the app.
enum Wildcard {
    static func matches(_ text: String, pattern: String) -> Bool {
        let t = Array(text.lowercased()), p = Array(pattern.lowercased())
        var ti = 0, pi = 0, star = -1, mark = 0
        while ti < t.count {
            if pi < p.count, p[pi] == "*" {
                star = pi; mark = ti; pi += 1
            } else if pi < p.count, p[pi] == "?" || p[pi] == t[ti] {
                ti += 1; pi += 1
            } else if star >= 0 {
                pi = star + 1; mark += 1; ti = mark
            } else {
                return false
            }
        }
        while pi < p.count, p[pi] == "*" { pi += 1 }
        return pi == p.count
    }
}
