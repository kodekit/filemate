import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

public enum FileKind: String, Codable, CaseIterable, Sendable {
    case image, document, video, audio, archive, application, folder, other

    public var title: String {
        switch self {
        case .image: "Image"
        case .document: "Document"
        case .video: "Video"
        case .audio: "Audio"
        case .archive: "Archive"
        case .application: "App or installer"
        case .folder: "Folder"
        case .other: "Other"
        }
    }

    /// The folder name that the {kind} token produces.
    public var folderName: String {
        switch self {
        case .image: "Images"
        case .document: "Documents"
        case .video: "Videos"
        case .audio: "Audio"
        case .archive: "Archives"
        case .application: "Apps"
        case .folder: "Folders"
        case .other: "Other"
        }
    }

    /// Decides from the extension alone, so nothing has to be opened. A fixed table answers for
    /// common types and gives the same result on every Mac. The system's type registry fills in the rest.
    public static func of(name: String, isFolder: Bool) -> FileKind {
        if isFolder { return .folder }
        let ext = (name as NSString).pathExtension.lowercased()
        if ext.isEmpty { return .other }
        if let known = table[ext] { return known }
        #if canImport(UniformTypeIdentifiers)
        if let type = UTType(filenameExtension: ext), !type.isDynamic {
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
            if type.conforms(to: .audio) { return .audio }
            if type.conforms(to: .archive) { return .archive }
            if type.conforms(to: .application) { return .application }
            if type.conforms(to: .text) || type.conforms(to: .compositeContent) { return .document }
        }
        #endif
        return .other
    }

    private static let table: [String: FileKind] = {
        let groups: [(FileKind, String)] = [
            (.image, "jpg jpeg png gif heic heif tif tiff webp avif bmp svg ico icns psd ai eps raw dng cr2 cr3 nef arw orf rw2 raf sketch fig xcf jxl"),
            (.document, "pdf doc docx dot dotx xls xlsx xlsm ppt pptx pps ppsx pages numbers key odt ods odp rtf rtfd txt md markdown csv tsv epub mobi azw3 tex html htm xml json yaml yml log ics vcf eml msg"),
            (.video, "mp4 m4v mov avi mkv webm wmv flv mpg mpeg 3gp ts m2ts mts vob ogv"),
            (.audio, "mp3 m4a m4b aac wav aif aiff flac alac ogg oga opus wma mid midi caf amr"),
            (.archive, "zip rar 7z tar gz tgz bz2 tbz xz txz zst lz lzma z cab cpio sitx sit"),
            (.application, "app dmg pkg mpkg xip iso exe msi apk ipa jar"),
        ]
        var result: [String: FileKind] = [:]
        for (kind, list) in groups {
            for ext in list.split(separator: " ") { result[String(ext)] = kind }
        }
        return result
    }()
}
