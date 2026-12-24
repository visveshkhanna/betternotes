
## Installing

BetterNotes needs macOS 15 or later, on Apple silicon or Intel. Open the `.dmg`
and drag BetterNotes to Applications.

It isn't signed with an Apple certificate, so macOS blocks it the first time:

1. Open BetterNotes, then choose **Done** in the warning.
2. Open **System Settings › Privacy & Security**, scroll down to the message
   about BetterNotes, and choose **Open Anyway**.

Or run `xattr -dr com.apple.quarantine /Applications/BetterNotes.app` once.

To check that a download was built here from this source, run
`gh attestation verify <file> --repo visveshkhanna/betternotes`.
