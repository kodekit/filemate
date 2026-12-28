import Foundation

/// Tells which names FileMate should leave alone and which are unfinished downloads.
enum IncomingFilter {
    private static let partialExtensions: Set<String> = [
        "download", "crdownload", "part", "partial", "opdownload", "aria2", "!ut", "filepart",
    ]

    /// Hidden files, Finder's folder icon file, Office lock files and unfinished downloads.
    static func ignores(_ name: String) -> Bool {
        name.hasPrefix(".") || name == "Icon\r" || name.hasPrefix("~$")
            || partialExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// True while another program is still producing the item, judged from the file system alone.
    static func isStillArriving(_ item: FileItem) -> Bool {
        // Firefox creates an empty "x.zip" and writes to "x.zip.part" next to it.
        for ext in ["part", "crdownload"] where (try? FileItem.read("\(item.path).\(ext)")) != nil { return true }
        // Finder gives items it is still copying a creation date of 24 January 1984.
        return abs(item.created.timeIntervalSince1970 - 443_750_400) < 86_400
    }
}
