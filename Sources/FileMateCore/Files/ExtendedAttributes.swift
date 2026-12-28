import Foundation
#if canImport(Darwin)
import Darwin
#else
import CLinux
import Glibc
#endif

/// Reads the property lists that macOS keeps in extended attributes.
enum ExtendedAttributes {
    static let tags = "com.apple.metadata:_kMDItemUserTags"
    static let whereFroms = "com.apple.metadata:kMDItemWhereFroms"

    static func strings(_ attribute: String, at path: String) -> [String] {
        guard let data = read(attribute, at: path),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String]
        else { return [] }
        return list
    }

    static func setStrings(_ values: [String], for attribute: String, at path: String) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        let status = data.withUnsafeBytes { bytes in
            #if canImport(Darwin)
            setxattr(path, attribute, bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW)
            #else
            lsetxattr(path, "user." + attribute, bytes.baseAddress, bytes.count, 0)
            #endif
        }
        guard status == 0 else { throw FileMateError.posix(errno, path) }
    }

    /// Tags are stored as "Name" or "Name\n<color number>".
    static func tagNames(at path: String) -> [String] {
        strings(tags, at: path).map { String($0.split(separator: "\n", maxSplits: 1).first ?? "") }.filter { !$0.isEmpty }
    }

    private static func read(_ attribute: String, at path: String) -> Data? {
        func call(_ buffer: UnsafeMutableRawPointer?, _ size: Int) -> Int {
            #if canImport(Darwin)
            getxattr(path, attribute, buffer, size, 0, XATTR_NOFOLLOW)
            #else
            lgetxattr(path, "user." + attribute, buffer, size)
            #endif
        }
        let size = call(nil, 0)
        guard size > 0, size < 1 << 20 else { return nil }
        var data = Data(count: size)
        let length = data.withUnsafeMutableBytes { call($0.baseAddress, size) }
        return length > 0 ? data.prefix(length) : nil
    }
}
