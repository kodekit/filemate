import Foundation

public enum FolderChange: Sendable {
    /// Something changed directly inside these directories.
    case directories([String])
    /// Events were dropped or a disk came or went, so everything has to be checked.
    case everything
}

public protocol FolderWatching: AnyObject, Sendable {
    /// Replaces the watched set.
    func watch(_ paths: [String], onChange: @escaping @Sendable (FolderChange) -> Void)
    func stop()
}

#if canImport(CoreServices)
import CoreServices

/// Watches folders with FSEvents. The kernel does the work, so FileMate uses no CPU while
/// nothing changes. Directory-level events are enough because the engine compares listings.
public final class FSEventsWatcher: FolderWatching, @unchecked Sendable {
    private final class Handler {
        let call: @Sendable (FolderChange) -> Void
        init(_ call: @escaping @Sendable (FolderChange) -> Void) { self.call = call }
    }

    private let queue = DispatchQueue(label: "FileMate.FSEvents", qos: .utility)
    private let lock = NSLock()
    private var stream: FSEventStreamRef?

    public init() {}
    deinit { stop() }

    public func watch(_ paths: [String], onChange: @escaping @Sendable (FolderChange) -> Void) {
        stop()
        guard !paths.isEmpty else { return }
        let handler = Handler(onChange)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                return UnsafeRawPointer(Unmanaged<Handler>.fromOpaque(info).retain().toOpaque())
            },
            release: { info in
                guard let info else { return }
                Unmanaged<Handler>.fromOpaque(info).release()
            },
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, rawPaths, flags, _ in
            guard let info else { return }
            let handler = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
            let special = FSEventStreamEventFlags(
                kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped
                    | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)
            if (0..<count).contains(where: { flags[$0] & special != 0 }) { return handler.call(.everything) }
            let paths = Unmanaged<CFArray>.fromOpaque(rawPaths).takeUnretainedValue() as? [String] ?? []
            handler.call(.directories(Array(Set(paths.map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 }))))
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        guard let new = FSEventStreamCreate(nil, callback, &context, paths as CFArray,
                                            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, flags) else { return }
        FSEventStreamSetDispatchQueue(new, queue)
        FSEventStreamStart(new)
        lock.withLock { stream = new }
    }

    public func stop() {
        let old = lock.withLock { () -> FSEventStreamRef? in
            defer { stream = nil }
            return stream
        }
        guard let old else { return }
        FSEventStreamStop(old)
        FSEventStreamInvalidate(old)
        FSEventStreamRelease(old)
    }
}
#endif
