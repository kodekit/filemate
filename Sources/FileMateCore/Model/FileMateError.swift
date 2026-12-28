import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Errors carry a sentence that can be shown to the user as it is.
public struct FileMateError: LocalizedError, Equatable, Sendable {
    public enum Reason: Sendable {
        case missing, denied, conflict, unavailable, invalid, changed, system
    }

    public let reason: Reason
    public let message: String

    public init(_ reason: Reason, _ message: String) {
        self.reason = reason
        self.message = message
    }

    public var errorDescription: String? { message }

    /// Turns the current `errno` into a readable error about `path`.
    static func posix(_ code: Int32, _ path: String) -> FileMateError {
        let name = PathTools.name(of: path)
        switch code {
        case ENOENT: return .init(.missing, "“\(name)” no longer exists.")
        case EACCES, EPERM:
            return .init(.denied, "macOS did not allow access to “\(name)”. It may be locked, or FileMate may need permission in System Settings > Privacy & Security.")
        case EEXIST, ENOTEMPTY: return .init(.conflict, "An item named “\(name)” already exists.")
        case ENOSPC: return .init(.system, "There is not enough free space for “\(name)”.")
        case EROFS: return .init(.denied, "“\(name)” is on a read-only disk.")
        default: return .init(.system, "“\(name)”: \(String(cString: strerror(code))).")
        }
    }
}
