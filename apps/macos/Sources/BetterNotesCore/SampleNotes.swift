import Foundation

/// Notes for a new library, and for trying the app out. They all go in one notebook, so
/// they can be trashed together.
public enum SampleNotes {
    public static let notebook = NotebookPath(components: ["Samples"])!
    public static let welcome = NotePath(notebook: notebook, fileName: "Welcome to BetterNotes.md")!

    struct Sample {
        let path: NotePath
        let header: FrontMatter
        let body: String

        init(_ path: String, tags: [String] = [], status: NoteStatus = .none, pinned: Bool = false, _ body: String) {
            self.path = NotePath(SampleNotes.notebook.name + "/" + path)!
            var header = FrontMatter()
            header.tags = tags
            header.status = status
            header.pinned = pinned
            self.header = header
            self.body = body + "\n"
        }
    }

    /// Most recently edited first.
    static let all = [
        Sample("Welcome to BetterNotes.md", tags: ["start-here"], pinned: true, """
        This is a sample note. Change anything you like.

        ## Things to try

        - [x] Open BetterNotes
        - [ ] Click the box on this line to tick it
        - [ ] Click **No Status** under the title and choose **Active**
        - [ ] Drag this note onto a status or tag in the sidebar
        - [ ] Press ⌘P and type `dal` to jump to a recipe
        - [ ] Press ⇧⌘F and search for `status:active`
        - [ ] Press ⌥⌘P to see the note and its preview side by side
        - [ ] ⌘-click three notes in the list to change them together
        - [ ] Press ⇧⌘D to hide the side panes, and again to bring them back

        ## Good to know

        Every note is a plain Markdown file and every notebook is a folder, so other apps can open them too.

        When you're done, right-click the **Samples** notebook and move it to the trash. To get these notes back, choose **Help › Add Sample Notes**.
        """),
        Sample("Markdown tour.md", tags: ["start-here", "markdown"], """
        Press ⇧⌘P to switch between writing and preview.

        ## Text

        **Bold** (⌘B), *italic* (⌘I), ~~struck out~~ (⇧⌘X), `code` (⌘E) and [a link](https://commonmark.org/help/) (⌘K).

        > A quote stands apart from the rest of the text.

        ## Lists

        1. Numbers carry on when you press Return
        2. Tab moves an item in
           - and bullets can sit inside

        - [x] A finished task
        - [ ] A task still to do

        ## Code

        ```swift
        func greet(_ name: String) -> String {
            "Hello, \\(name)"
        }
        ```

        ## Tables

        | Shortcut | What it does |
        | -------- | ------------ |
        | ⌘N       | New note     |
        | ⌘P       | Quick Open   |
        | ⇧⌘F      | Search       |

        ---

        Press ⇧⌘O to jump to a heading in a long note.
        """),
        Sample("Work/Website redesign.md", tags: ["design", "web"], status: .active, """
        Goal: a home page that loads in under a second and says what we do in one sentence.

        ## This week

        - [x] Collect feedback on the current page
        - [x] Sketch three layouts
        - [ ] Pick one and build a rough version
        - [ ] Test it on a slow phone

        ## Decisions

        - One typeface, two weights.
        - No carousel. Hardly anyone goes past the first slide.
        """),
        Sample("Work/Team meeting.md", tags: ["meeting"], status: .completed, """
        ## Agreed

        - Ship small changes every week instead of one big release.
        - Keep Fridays free of meetings.

        ## To do

        - [x] Share these notes
        - [x] Move the Friday call to Thursday
        """),
        Sample("Work/Newsletter idea.md", tags: ["writing"], status: .dropped, """
        A monthly email with three links and one tip.

        Dropped because nobody had time to write it every month. Worth another look if that changes.
        """),
        Sample("Travel/Kyoto in April.md", tags: ["travel", "japan"], status: .onHold, """
        On hold until the dates are fixed.

        ## Places

        - Fushimi Inari, early, before the crowds
        - Arashiyama bamboo grove
        - Nishiki Market for lunch

        ## Packing

        - [ ] Rain jacket
        - [ ] Comfortable shoes
        - [ ] Plug adapter
        """),
        Sample("Recipes/Weeknight dal.md", tags: ["cooking", "quick"], """
        Serves two. Takes about 30 minutes.

        ## Ingredients

        - 150 g red lentils
        - 1 onion and 3 garlic cloves
        - 1 tsp cumin seeds
        - ½ tsp turmeric
        - Salt and lemon

        ## Method

        1. Rinse the lentils and simmer them with the turmeric for 20 minutes.
        2. Fry the cumin, onion and garlic until golden.
        3. Stir everything together. Finish with salt and lemon.
        """),
        Sample("Reading list.md", tags: ["books"], status: .active, """
        - [x] The Design of Everyday Things, Don Norman
        - [ ] A Pattern Language, Christopher Alexander
        - [ ] Thinking in Systems, Donella Meadows
        """),
    ]
}

extension NoteStore {
    /// Adds the sample notes that aren't there. Never changes a file that is.
    public func addSampleNotes(now: Date = Date()) throws {
        // Written last to first, so the first one is the most recently edited.
        for sample in SampleNotes.all.reversed() {
            var header = sample.header
            header.created = now
            do {
                _ = try recreate(NoteDocument(header: header, body: sample.body).text, at: sample.path)
            } catch NoteStoreError.conflict {
                continue
            }
        }
    }
}
