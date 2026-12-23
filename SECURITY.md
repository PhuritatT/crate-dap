# Security policy

Crate reads local music, maintains an index and cover cache on the Mac, and writes playlists, imported FLACs and corrected copies only on request. Treat unexpected file changes, path traversal, writes outside the approved location, silent overwrites, and exposure of local data as potentially security-sensitive.

## Reporting a vulnerability

If private vulnerability reporting is enabled on the repository's GitHub Security tab, use it. If it is unavailable, request a private contact method from the maintainers in a public issue without including technical details. Do not post exploit instructions, credentials, private file paths, real library inventories, or device dumps in a public issue.

In a private report, include the affected release or commit, macOS version, a minimal reproducible example using synthetic data, expected and observed behavior, and the possible impact. Mention whether files were changed and whether a removable card was connected. Reproduce only on your own disposable directories or cards.

Coordinate disclosure with the maintainers during investigation and fix verification. There is no published response-time commitment or supported-version schedule. Review published release information and verify whether the version in use contains any announced fix.
