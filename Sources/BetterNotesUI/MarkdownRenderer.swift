import AppKit
import BetterNotesCore

/// Turns Markdown into formatted text for the preview. Safe to run away from the main thread.
struct MarkdownRenderer {
    /// Links with this scheme tick the task with that number, counting from the top of the note.
    static let taskScheme = "betternotes-task"

    /// Nobody else touches the text after it's made, so it can move between threads.
    struct Result: @unchecked Sendable {
        let text: NSAttributedString
        /// Where each heading starts in the text.
        var headings: [Int] = []
    }

    static func render(_ markdown: String) -> Result {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .full
        options.failurePolicy = .returnPartiallyParsedIfPossible
        guard let parsed = try? AttributedString(markdown: markdown, options: options) else {
            return Result(text: NSAttributedString(string: markdown, attributes: Theme.bodyAttributes))
        }
        var renderer = MarkdownRenderer(taskCount: MarkdownEditing.taskBoxes(in: markdown as NSString).count)
        // Runs that share the same structure form one paragraph, heading, table cell or code block.
        var start = parsed.startIndex
        var current: PresentationIntent??
        for (intent, range) in parsed.runs[\.presentationIntent] {
            if let known = current, known != intent {
                renderer.addBlock(known, parsed[start..<range.lowerBound])
                start = range.lowerBound
            }
            current = .some(intent)
        }
        if let current { renderer.addBlock(current, parsed[start..<parsed.endIndex]) }
        renderer.endTable()

        // If the two readings of the note disagree about its tasks, a click could tick the wrong one.
        if renderer.tasksSeen != renderer.taskCount { renderer.removeTaskLinks() }
        return Result(text: renderer.output, headings: renderer.headings)
    }

    private let output = NSMutableAttributedString()
    private let taskCount: Int
    private var tasksSeen = 0
    private var headings: [Int] = []
    private var startedItems = Set<Int>()
    private var quotes: [Int: NSTextBlock] = [:]

    private struct Table {
        let id: Int
        let table: NSTextTable
        let alignments: [NSTextAlignment]
        var row = 0
        var rowID: Int?
        var nextColumn = 0
    }
    private var table: Table?
    private var endsWithBox = false

    private init(taskCount: Int) { self.taskCount = taskCount }

    // MARK: Blocks

    private mutating func addBlock(_ intent: PresentationIntent?, _ content: AttributedSubstring) {
        let components = intent?.components ?? []
        if let id = components.first(where: { if case .table = $0.kind { true } else { false } })?.identity {
            if table?.id != id { endTable() }
            addCell(components, content)
            return
        }
        endTable()

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = Theme.lineHeight
        paragraph.paragraphSpacing = 10
        var blocks: [NSTextBlock] = []
        var size = Theme.bodySize
        var traits: NSFontDescriptor.SymbolicTraits = []
        var color = Theme.ink
        var level = 0
        var item: (number: Int, id: Int)?
        var isOrdered = false
        var isCode = false

        // From the innermost structure outwards.
        for component in components {
            switch component.kind {
            case .header(let heading):
                size = Theme.scaled([26, 21, 18, 16][min(heading, 4) - 1])
                traits.insert(.bold)
                headings.append(output.length)
                paragraph.paragraphSpacingBefore = output.length == 0 ? 0 : 12
                paragraph.lineHeightMultiple = 1.1
            case .listItem(let number): if item == nil { item = (number, component.identity) }
            case .orderedList, .unorderedList:
                if level == 0, case .orderedList = component.kind { isOrdered = true }
                level += 1
            case .codeBlock:
                isCode = true
                blocks.insert(Self.box(Theme.codeFill, padding: 12), at: 0)
            case .blockQuote:
                color = .secondaryLabelColor
                blocks.insert(quote(component.identity), at: 0)
            case .thematicBreak:
                addRule()
                return
            default: break
            }
        }
        paragraph.textBlocks = blocks
        defer { endsWithBox = !blocks.isEmpty }

        var text: NSMutableAttributedString
        if isCode {
            var code = String(content.characters)
            if code.hasSuffix("\n") { code.removeLast() }
            // One paragraph, so the box around it has no gaps.
            code = code.replacingOccurrences(of: "\n", with: "\u{2028}")
            text = NSMutableAttributedString(string: code, attributes: [
                .font: Fonts.font(size: size, traits: .monoSpace), .foregroundColor: Theme.ink,
            ])
            paragraph.lineHeightMultiple = 1.15
            paragraph.paragraphSpacing = 0
        } else {
            text = inline(content, size: size, traits: traits, color: color)
        }

        if level > 0 {
            let indent = CGFloat(level) * 24
            paragraph.headIndent = indent
            paragraph.firstLineHeadIndent = indent
            paragraph.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
            paragraph.paragraphSpacing = 4
            if let item, startedItems.insert(item.id).inserted {
                paragraph.firstLineHeadIndent = indent - 18
                let marker = takeTask(from: &text, size: size)
                    ?? NSAttributedString(string: isOrdered ? "\(item.number)." : level == 1 ? "•" : "◦", attributes: [
                        .font: Fonts.font(size: size, traits: []), .foregroundColor: Theme.pin,
                    ])
                text.insert(NSAttributedString(string: "\t", attributes: [.font: Fonts.font(size: size, traits: [])]), at: 0)
                text.insert(marker, at: 0)
            }
        }
        append(text, paragraph)
    }

    private func append(_ text: NSMutableAttributedString, _ paragraph: NSParagraphStyle) {
        text.append(NSAttributedString(string: "\n", attributes: [.font: Fonts.font(size: Theme.bodySize, traits: [])]))
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        output.append(text)
    }

    /// Removes `[ ]` from the start of an item and returns a box that can be clicked.
    private mutating func takeTask(from text: inout NSMutableAttributedString, size: CGFloat) -> NSAttributedString? {
        let start = text.string.prefix(4)
        let isDone = ["[x] ", "[X] ", "[x]", "[X]"].contains(start)
        guard isDone || start == "[ ] " || start == "[ ]" else { return nil }
        text.deleteCharacters(in: NSRange(location: 0, length: start.utf16.count))
        if isDone {
            text.addAttribute(
                .foregroundColor, value: NSColor.secondaryLabelColor, range: NSRange(location: 0, length: text.length))
        }
        defer { tasksSeen += 1 }
        return NSAttributedString(string: isDone ? "☑" : "☐", attributes: [
            .font: Fonts.font(size: size, traits: []), .foregroundColor: isDone ? NSColor.secondaryLabelColor : Theme.pin,
            .link: URL(string: "\(Self.taskScheme):\(tasksSeen)")!,
        ])
    }

    private func removeTaskLinks() {
        output.enumerateAttribute(.link, in: NSRange(location: 0, length: output.length)) { value, range, _ in
            if (value as? URL)?.scheme == Self.taskScheme { output.removeAttribute(.link, range: range) }
        }
    }

    /// Without a width, a block shrinks to one letter.
    private static func fullWidthBlock() -> NSTextBlock {
        let block = NSTextBlock()
        block.setContentWidth(100, type: .percentageValueType)
        return block
    }

    private static func box(_ fill: NSColor?, padding: CGFloat) -> NSTextBlock {
        let block = fullWidthBlock()
        block.backgroundColor = fill
        block.setWidth(padding, type: .absoluteValueType, for: .padding)
        block.setWidth(12, type: .absoluteValueType, for: .margin, edge: .maxY)
        return block
    }

    /// Paragraphs in the same quote share one block, so the line beside them is unbroken.
    private mutating func quote(_ id: Int) -> NSTextBlock {
        if let known = quotes[id] { return known }
        let block = Self.fullWidthBlock()
        block.setBorderColor(Theme.pin)
        block.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
        block.setWidth(12, type: .absoluteValueType, for: .padding, edge: .minX)
        block.setWidth(6, type: .absoluteValueType, for: .margin, edge: .minY)
        block.setWidth(12, type: .absoluteValueType, for: .margin, edge: .maxY)
        quotes[id] = block
        return block
    }

    private func addRule() {
        let block = Self.fullWidthBlock()
        block.setBorderColor(Theme.faint)
        block.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
        block.setWidth(10, type: .absoluteValueType, for: .margin, edge: .minY)
        let paragraph = NSMutableParagraphStyle()
        paragraph.textBlocks = [block]
        paragraph.maximumLineHeight = 10
        append(NSMutableAttributedString(string: " "), paragraph)
    }

    // MARK: Tables

    private mutating func addCell(_ components: [PresentationIntent.IntentType], _ content: AttributedSubstring) {
        var column = 0, rowID = 0
        var isHeader = false
        // Tables ignore the space below a box.
        if table == nil, endsWithBox { addGap() }
        endsWithBox = false
        for component in components {
            switch component.kind {
            case .tableCell(let index): column = index
            case .tableHeaderRow: isHeader = true; rowID = component.identity
            case .tableRow: rowID = component.identity
            case .table(let columns) where table == nil:
                let new = NSTextTable()
                new.numberOfColumns = columns.count
                new.collapsesBorders = true
                table = Table(id: component.identity, table: new, alignments: columns.map {
                    switch $0.alignment {
                    case .center: .center
                    case .right: .right
                    default: .left
                    }
                })
            default: break
            }
        }
        if table?.rowID != rowID {
            finishRow()
            table?.rowID = rowID
        }
        // The parser leaves out empty cells.
        while let next = table?.nextColumn, next < column { addCell(NSMutableAttributedString(), isHeader: isHeader) }
        addCell(
            inline(content, size: Theme.bodySize - 1, traits: isHeader ? .bold : [], color: Theme.ink), isHeader: isHeader)
    }

    private mutating func addCell(_ text: NSMutableAttributedString, isHeader: Bool) {
        guard let table, table.nextColumn < table.alignments.count else { return }
        let cell = NSTextTableBlock(
            table: table.table, startingRow: table.row, rowSpan: 1, startingColumn: table.nextColumn, columnSpan: 1)
        cell.setBorderColor(Theme.rule)
        cell.setWidth(1, type: .absoluteValueType, for: .border)
        cell.setWidth(6, type: .absoluteValueType, for: .padding)
        if isHeader { cell.backgroundColor = Theme.codeFill }
        let paragraph = NSMutableParagraphStyle()
        paragraph.textBlocks = [cell]
        paragraph.alignment = table.alignments[table.nextColumn]
        append(text, paragraph)
        self.table?.nextColumn += 1
    }

    private mutating func finishRow() {
        guard let table, table.rowID != nil else { return }
        while let next = self.table?.nextColumn, next < table.alignments.count {
            addCell(NSMutableAttributedString(), isHeader: table.row == 0)
        }
        self.table?.row += 1
        self.table?.nextColumn = 0
    }

    private mutating func endTable() {
        guard table != nil else { return }
        finishRow()
        table = nil
        addGap()
    }

    private func addGap() {
        let gap = NSMutableParagraphStyle()
        gap.maximumLineHeight = 10
        append(NSMutableAttributedString(), gap)
    }

    // MARK: Words

    private func inline(
        _ content: AttributedSubstring, size: CGFloat, traits: NSFontDescriptor.SymbolicTraits, color: NSColor
    ) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        for run in content.runs {
            let intent = run.inlinePresentationIntent ?? []
            var traits = traits
            if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
            if intent.contains(.emphasized) { traits.insert(.italic) }
            if intent.contains(.code) { traits.insert(.monoSpace) }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: Fonts.font(size: size, traits: traits),
                .foregroundColor: intent.contains(.code) ? Theme.code : color,
            ]
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            var text = String(content.characters[run.range])
            if intent.contains(.lineBreak) { text = "\u{2028}" }
            if let link = run.link {
                attributes[.foregroundColor] = Theme.link
                attributes[.toolTip] = link.absoluteString
                attributes[.link] = link
            } else if run.imageURL != nil {
                text = "[image: \(text)]"
                attributes[.foregroundColor] = NSColor.secondaryLabelColor
            }
            result.append(NSAttributedString(
                string: text.replacingOccurrences(of: "\n", with: "\u{2028}"), attributes: attributes))
        }
        return result
    }
}
