# Security policy

## Supported versions

Security fixes go into the latest release. Please update first, and check whether the problem still happens.

## Reporting a vulnerability

**Do not open a public issue.** Report it privately through [GitHub's vulnerability reporting](https://github.com/visveshkhanna/betternotes/security/advisories/new).

Please include the BetterNotes version (BetterNotes › About BetterNotes), your macOS version, what an attacker can do, and steps to reproduce it. Never send real notes.

## What is in scope

- Reading or writing a file outside the notes folder.
- A note that runs code, or opens a link you didn't click.
- Anything the app sends over the network. It should send nothing.
- Release files that don't match their [build provenance](https://github.com/visveshkhanna/betternotes/attestations).

Builds are not signed with an Apple certificate, which is known and documented. Notes are plain files and are not encrypted: anyone who can read your files can read them.
