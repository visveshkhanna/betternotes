import CoreServices
import Foundation

public enum FolderChange: Equatable, Sendable {
    /// Only these files changed. The paths are absolute.
    case files([String])
    /// Folders changed, or too much happened to list.
    case anything
}

/// Calls back shortly after anything inside a folder changes, whichever program changed it.
public final class FolderWatcher: @unchecked Sendable {
    // Only touched in init and deinit.
    private var stream: FSEventStreamRef?
    private let folder: String
    /// The folder's path without links, which is how macOS reports changes.
    private let realFolder: String
    private let onChange: @Sendable (FolderChange) -> Void

    public init?(folder: URL, onChange: @escaping @Sendable (FolderChange) -> Void) {
        self.onChange = onChange
        self.folder = folder.path
        guard let real = realpath(folder.path, nil) else { return nil }
        realFolder = String(cString: real)
        free(real)

        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
            | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagUseCFTypes
        guard let stream = FSEventStreamCreate(
            nil,
            { _, info, count, paths, flags, _ in
                let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
                Unmanaged<FolderWatcher>.fromOpaque(info!).takeUnretainedValue()
                    .report(paths, UnsafeBufferPointer(start: flags, count: count))
            },
            &context, [folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.15, FSEventStreamCreateFlags(flags))
        else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else { return nil }
    }

    private func report(_ paths: [String], _ flags: UnsafeBufferPointer<FSEventStreamEventFlags>) {
        let needsFullScan = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged
            | kFSEventStreamEventFlagItemIsDir | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount
        guard paths.count == flags.count, flags.allSatisfy({ Int($0) & needsFullScan == 0 }) else {
            return onChange(.anything)
        }
        let files = Set(paths).compactMap { path -> String? in
            guard path.hasPrefix(realFolder + "/") else { return nil }
            return folder + path.dropFirst(realFolder.count)
        }
        onChange(.files(files))
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
