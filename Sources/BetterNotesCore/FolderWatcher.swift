import CoreServices
import Foundation

/// Calls back shortly after anything inside a folder changes, whichever program changed it.
public final class FolderWatcher: @unchecked Sendable {
    // Only touched in init and deinit.
    private var stream: FSEventStreamRef?
    private let onChange: @Sendable () -> Void

    public init?(folder: URL, onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
            | kFSEventStreamCreateFlagWatchRoot
        guard let stream = FSEventStreamCreate(
            nil,
            { _, info, _, _, _, _ in
                Unmanaged<FolderWatcher>.fromOpaque(info!).takeUnretainedValue().onChange()
            },
            &context, [folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.15, FSEventStreamCreateFlags(flags))
        else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else { return nil }
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
