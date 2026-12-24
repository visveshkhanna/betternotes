import AppKit
import BetterNotesCore

enum ViewMode: Int {
    case edit, both, preview
}

final class EditorViewController: NSViewController, NSTextViewDelegate, NSTextFieldDelegate {
    /// The open note's file moved, or the note closed.
    var onPathChange: (NotePath?) -> Void = { _ in }
    /// The app itself changed files, so the list should catch up now.
    var onFilesChanged: () -> Void = {}
    /// Finds a note whose file was renamed by another program.
    var findMovedFile: (UInt64) -> NotePath? = { _ in nil }

    private(set) var session: EditingSession?

    let titleField = NSTextField()
    let textView = NoteTextView(usingTextLayoutManager: true)
    let banner = Banner()
    let metadata = MetadataBar()
    let empty = EmptyView()
    /// What to say while no note is open.
    var emptyMessage = "" { didSet { if emptyMessage != oldValue { update() } } }
    private var openProblem: String?
    let several = SelectionView()
    /// Set while several notes are selected and none is open.
    var showsSeveral = false { didSet { if showsSeveral != oldValue { update() } } }

    private let store: NoteStore
    private let scroll = NSScrollView()
    private let undo = UndoManager()
    private let styler = MarkdownStyler()
    private let columns = NSStackView()
    /// Exists only while a preview is showing, so that it takes no memory otherwise.
    private(set) var preview: PreviewView?
    private var previewTimer: Timer?
    private var scrollObserver: (any NSObjectProtocol)?

    var mode = ViewMode.edit {
        didSet { if mode != oldValue { modeChanged() } }
    }
    private var titleLeading: NSLayoutConstraint!
    private var saveTimer: Timer?
    private var saveProblem: String?

    init(store: NoteStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    // MARK: Layout

    override func loadView() {
        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.font = Theme.titleFont
        titleField.textColor = Theme.ink
        titleField.placeholderString = "Title"
        titleField.cell?.isScrollable = true
        titleField.delegate = self
        titleField.setAccessibilityLabel("Title")

        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        // Markdown needs straight quotes and plain dashes.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.typingAttributes = Theme.bodyAttributes
        textView.insertionPointColor = Theme.pin
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.delegate = self
        textView.setAccessibilityLabel("Note")

        styler.attach(to: textView)

        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false

        metadata.onPin = { [weak self] in self?.changeHeader { $0.pinned.toggle() } }
        metadata.onTags = { [weak self] tags in self?.changeHeader { if $0.tags != tags { $0.tags = tags } } }

        let page = ColorView(Theme.page)
        view = page
        columns.distribution = .fillEqually
        columns.spacing = 0
        columns.addArrangedSubview(scroll)
        for subview in [banner, titleField, metadata, columns] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            page.addSubview(subview)
        }
        empty.center(in: page)
        several.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(several)
        titleLeading = titleField.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: Theme.sideMargin)
        let safe = page.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: safe.topAnchor),
            banner.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            several.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            several.centerYAnchor.constraint(equalTo: page.centerYAnchor),
            titleField.topAnchor.constraint(equalTo: banner.bottomAnchor, constant: 18),
            titleLeading,
            titleField.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            metadata.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 6),
            // The buttons have room around their icons. This lines the icon up with the title.
            metadata.leadingAnchor.constraint(equalTo: titleField.leadingAnchor, constant: -13),
            metadata.trailingAnchor.constraint(equalTo: titleField.trailingAnchor),
            columns.topAnchor.constraint(equalTo: metadata.bottomAnchor, constant: 8),
            columns.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            columns.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            columns.bottomAnchor.constraint(equalTo: page.bottomAnchor),
        ])
        update()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let columnWidth = mode == .both ? view.bounds.width / 2 : view.bounds.width
        let margin = max(columnWidth < 320 ? 18 : Theme.sideMargin, (columnWidth - Theme.textWidth) / 2)
        metadata.isNarrow = view.bounds.width < 480
        several.isNarrow = view.bounds.width < 480
        titleLeading.constant = margin
        let padding = textView.textContainer?.lineFragmentPadding ?? 0
        let inset = NSSize(width: margin - padding, height: 12)
        if textView.textContainerInset != inset { textView.textContainerInset = inset }
        if let preview, preview.textView.textContainerInset != inset { preview.textView.textContainerInset = inset }
    }

    // MARK: Preview

    private func modeChanged() {
        guard isViewLoaded else { return }
        let hadFocus = view.window?.firstResponder === textView || view.window?.firstResponder === preview?.textView
        let position = scrollFraction
        if mode == .edit {
            previewTimer?.invalidate()
            preview?.removeFromSuperview()
            preview = nil
        } else if preview == nil {
            let new = PreviewView()
            new.onTask = { [weak self] in self?.toggleTask(number: $0) }
            columns.addArrangedSubview(new)
            preview = new
        }
        scroll.isHidden = mode == .preview
        if mode == .both, scrollObserver == nil {
            scroll.contentView.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { if let self { self.preview?.scroll(toFraction: self.scrollFraction) } }
            }
        } else if mode != .both, let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
            self.scrollObserver = nil
        }
        view.needsLayout = true
        update()
        renderPreview { [weak self] in self?.preview?.scroll(toFraction: position) }
        if hadFocus { view.window?.makeFirstResponder(mode == .preview ? preview?.textView : textView) }
    }

    /// How far through the note the top of the editor is, by characters.
    private var scrollFraction: Double {
        let length = textView.textStorage?.length ?? 0
        let top = scroll.contentView.bounds.minY
        guard length > 0, top > textView.textContainerInset.height else { return 0 }
        return Double(textView.characterIndexForInsertion(at: NSPoint(x: textView.textContainerInset.width, y: top + 1)))
            / Double(length)
    }

    /// Redraws everything after the text size changed.
    func textSizeChanged() {
        guard let storage = textView.textStorage else { return }
        storage.setAttributes(Theme.bodyAttributes, range: NSRange(location: 0, length: storage.length))
        textView.typingAttributes = Theme.bodyAttributes
        if preview != nil { renderPreview() }
    }

    private func renderPreview(then finished: @escaping () -> Void = {}) {
        previewTimer?.invalidate()
        previewTimer = nil
        preview?.show(session == nil ? "" : textView.string, then: finished)
    }

    private func toggleTask(number: Int) {
        let boxes = MarkdownEditing.taskBoxes(in: textView.string as NSString)
        if boxes.indices.contains(number) { _ = textView.clickTask(at: boxes[number]) }
        renderPreview()
    }

    // MARK: Opening

    /// Opens a note after saving the current one. Returns false if that save failed.
    @discardableResult
    func open(_ path: NotePath?) -> Bool {
        if let path, path == session?.path { return true }
        guard prepareToLeave() else { return false }
        session = nil
        openProblem = nil
        if let path {
            do {
                let note = try store.read(path)
                session = EditingSession(path: path, note: note)
                preview?.clear()
                setBody(NoteDocument(text: note.text).body)
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                textView.scroll(.zero)
            } catch {
                openProblem = error.localizedDescription
            }
        }
        if session == nil { setBody("") }
        update()
        return true
    }

    /// Scrolls to the first of these words and flashes it.
    func reveal(_ words: [String]) {
        let text = textView.string
        guard let match = SearchMatch.first(of: words, in: text) else { return }
        let range = NSRange(match, in: text)
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        // Wait for the scroll to be laid out, or the flash appears in the wrong place.
        DispatchQueue.main.async { [weak textView] in
            guard let textView, textView.selectedRange() == range else { return }
            textView.showFindIndicator(for: range)
        }
    }

    /// Brings a heading to the top. `number` counts the headings that `MarkdownEditing.headings` finds.
    func reveal(_ heading: MarkdownEditing.Heading, number: Int, of count: Int) {
        if mode == .preview {
            preview?.scroll(toHeading: number, of: count, fallback: Double(heading.location) / Double(max(1, textView.string.utf16.count)))
            view.window?.makeFirstResponder(preview?.textView)
            return
        }
        let range = (textView.string as NSString).lineRange(for: NSRange(location: heading.location, length: 0))
        view.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: heading.location, length: 0))
        // Scrolling to the end first leaves the heading at the top instead of the bottom.
        textView.scrollToEndOfDocument(nil)
        textView.scrollRangeToVisible(range)
        DispatchQueue.main.async { [weak textView] in
            guard let textView, NSMaxRange(range) <= textView.string.utf16.count else { return }
            textView.showFindIndicator(for: range)
        }
    }

    func focusTitle() {
        view.window?.makeFirstResponder(titleField)
        titleField.currentEditor()?.selectAll(nil)
    }

    /// Replaces only the part that differs, which keeps the cursor and scroll position steady.
    private func setBody(_ body: String) {
        guard let storage = textView.textStorage else { return }
        let old = storage.string as NSString, new = body as NSString
        let shorter = min(old.length, new.length)
        var start = 0
        while start < shorter, old.character(at: start) == new.character(at: start) { start += 1 }
        var end = 0
        while end < shorter - start,
              old.character(at: old.length - 1 - end) == new.character(at: new.length - 1 - end) { end += 1 }
        let replacement = new.substring(with: NSRange(location: start, length: new.length - start - end))
        storage.replaceCharacters(
            in: NSRange(location: start, length: old.length - start - end),
            with: NSAttributedString(string: replacement, attributes: Theme.bodyAttributes))
        textView.typingAttributes = Theme.bodyAttributes
        // Old undo steps no longer match the text.
        undo.removeAllActions()
        if preview != nil { renderPreview() }
    }

    // MARK: Saving

    /// Saves what's unsaved. Returns false if it couldn't be stored anywhere.
    /// An unanswered conflict is settled by keeping both versions.
    func prepareToLeave() -> Bool {
        commitTitle()
        if metadata.tags.currentEditor() != nil { metadata.onTags(metadata.enteredTags) }
        save()
        if case .conflicted(let disk) = session?.state {
            switch disk {
            case .missing: saveAgain()
            case .changed, .unreadable: keepBoth()
            }
        }
        return session == nil || session?.state == .clean
    }

    func save() {
        saveTimer?.invalidate()
        saveTimer = nil
        guard let session, session.state == .edited else { return }
        attempt {
            let outcome = try store.save(
                session.text(body: textView.string), to: session.path, expecting: session.version.hash)
            self.session?.finishedSave(outcome)
        }
    }

    func textDidChange(_ notification: Notification) {
        guard session != nil else { return }
        session?.edited()
        scheduleSave()
        if preview != nil, previewTimer == nil {
            previewTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.renderPreview() }
            }
        }
    }

    private func scheduleSave() {
        guard saveTimer == nil, session?.state == .edited else { return }
        saveTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    /// Changes status, pin or tags, and saves at once.
    func changeHeader(_ change: (inout FrontMatter) -> Void) {
        guard session?.path.area == .library else { return }
        session?.changeHeader(change)
        save()
        update()
        onFilesChanged()
    }

    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    /// Runs file work and shows any error above the note, where it stays until it's resolved.
    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
            saveProblem = nil
        } catch {
            saveProblem = error.localizedDescription
        }
        update()
    }

    // MARK: Changes from outside

    func checkFile() {
        guard let session else { return }
        var disk = store.diskState(of: session.path)
        if disk == .missing, let path = findMovedFile(session.version.fileNumber), path != session.path {
            self.session?.moved(to: path)
            disk = store.diskState(of: path)
            onPathChange(path)
        }
        switch self.session?.observed(disk, body: textView.string) {
        case .show(let body): setBody(body)
        case .close:
            self.session = nil
            setBody("")
            onPathChange(nil)
        case nil, .some(.none): break
        }
        scheduleSave()
        update()
    }

    private func keepMine() {
        session?.keepMine()
        save()
        onFilesChanged()
    }

    private func useTheirs() {
        guard case .conflicted(let disk) = session?.state else { return }
        if case .changed(let note) = disk {
            if case .show(let body) = session?.adopt(note, body: textView.string) { setBody(body) }
            update()
        } else {
            session = nil
            setBody("")
            update()
            onPathChange(nil)
        }
    }

    private func keepBoth() {
        guard let session else { return }
        attempt {
            try store.create(
                title: "\(title(of: session)) (my copy)", in: session.path.notebook,
                body: textView.string, header: session.header)
            useTheirs()
        }
        onFilesChanged()
    }

    private func saveAgain() {
        guard let session else { return }
        attempt {
            let version = try store.recreate(session.text(body: textView.string), at: session.path)
            self.session?.finishedSave(.saved(version))
        }
        onFilesChanged()
    }

    // MARK: Title

    private func title(of session: EditingSession) -> String {
        session.header.title ?? session.path.stem
    }

    func controlTextDidEndEditing(_ notification: Notification) { commitTitle() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) || selector == #selector(NSResponder.insertTab(_:))
        else { return false }
        if mode == .preview { mode = .edit }
        view.window?.makeFirstResponder(self.textView)
        return true
    }

    private func commitTitle() {
        guard let session, session.path.area == .library else { return }
        let wanted = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty, wanted != title(of: session) else {
            if wanted.isEmpty { titleField.stringValue = title(of: session) }
            return
        }
        save()
        // During a conflict the file isn't ours to rename yet.
        guard self.session?.state == .clean else { return }
        attempt {
            let path = try store.rename(session.path, to: wanted)
            fileMoved(to: path)
        }
        onFilesChanged()
    }

    /// Follows the open note after the app itself moved or renamed its file.
    func fileMoved(to path: NotePath) {
        session?.moved(to: path)
        if case .show(let body) = session?.observed(store.diskState(of: path), body: textView.string) { setBody(body) }
        update()
        onPathChange(path)
    }

    // MARK: Display

    private func update() {
        let isOpen = session != nil
        several.isHidden = isOpen || !showsSeveral
        empty.isHidden = isOpen || showsSeveral
        empty.show(openProblem ?? emptyMessage)
        titleField.isHidden = !isOpen
        columns.isHidden = !isOpen
        metadata.isHidden = !isOpen
        let isEditable = session?.path.area == .library
        textView.isEditable = isEditable
        titleField.isEditable = isEditable
        if let session { metadata.show(session.header, in: session.path) }
        if let session, titleField.currentEditor() == nil { titleField.stringValue = title(of: session) }

        if let saveProblem {
            banner.show("Couldn't save this note. \(saveProblem)", [
                ("Try Again", { [weak self] in self?.saveProblem = nil; self?.save(); self?.update() }),
            ])
        } else if case .conflicted(let disk) = session?.state {
            switch disk {
            case .changed:
                banner.show("Another program changed this note while you were editing it.", [
                    ("Keep Mine", { [weak self] in self?.keepMine() }),
                    ("Use the Other Version", { [weak self] in self?.useTheirs() }),
                    ("Keep Both", { [weak self] in self?.keepBoth() }),
                ])
            case .missing:
                banner.show("This note's file was deleted while you were editing it.", [
                    ("Save It Again", { [weak self] in self?.saveAgain() }),
                    ("Discard My Text", { [weak self] in self?.useTheirs() }),
                ])
            case .unreadable:
                banner.show("This note's file can't be read any more.", [
                    ("Save My Text as a New Note", { [weak self] in self?.keepBoth() }),
                ])
            }
        } else if session?.path.area == .trash {
            banner.show("This note is in the trash.", [
                ("Restore", { NSApp.sendAction(#selector(MainWindowController.restoreNote(_:)), to: nil, from: nil) }),
            ])
        } else {
            banner.hide()
        }
    }
}

/// A strip above the note for things that need an answer.
final class Banner: NSView {
    private let message = NSTextField(wrappingLabelWithString: "")
    private let buttons = NSStackView()
    private var actions: [() -> Void] = []
    private var collapsed: NSLayoutConstraint!

    var text: String? { isHidden ? nil : message.stringValue }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let stack = NSStackView(views: [message, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        clipsToBounds = true
        collapsed = heightAnchor.constraint(equalToConstant: 0)
        let bottom = stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
            bottom,
        ])
        hide()
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = Theme.bannerFill.cgColor }

    func show(_ text: String, _ choices: [(String, () -> Void)]) {
        guard isHidden || message.stringValue != text else { return }
        message.stringValue = text
        actions = choices.map(\.1)
        buttons.setViews(choices.enumerated().map { index, choice in
            let button = NSButton(title: choice.0, target: self, action: #selector(choose(_:)))
            button.tag = index
            return button
        }, in: .leading)
        isHidden = false
        collapsed.isActive = false
        NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    func hide() {
        isHidden = true
        collapsed.isActive = true
    }

    func press(_ title: String) {
        buttons.views.compactMap { $0 as? NSButton }.first { $0.title == title }?.performClick(nil)
    }

    @objc private func choose(_ sender: NSButton) { actions[sender.tag]() }
}
