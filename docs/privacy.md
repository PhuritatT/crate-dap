# Data handling

## Local storage

Crate reads the folder you choose. It records the selected root, file identities and relative paths, tags, missing fields, warnings, audio fingerprints and feature measurements in `~/Library/Application Support/Crate DAP/Library.json`. Extracted images stay in the adjacent `Artwork/` folder. Treat both as private. There is no telemetry, account, analytics service or automatic library upload.

A successful switch replaces the active index. Older cached images may remain. To start over, quit Crate and move the **Crate DAP** application support folder to a private backup location. Your source music and exported playlists live separately. Opening the app again starts without that index.

## Files on a player

- Scanning, browsing, changing a mix and previewing imports leave player files unchanged.
- Export creates one new playlist. Keep it beside the target `Music/` directory. Save a separate version under a new name when updating an existing mix.
- An approved import can create nested folders. Files are staged individually, verified by SHA-256, then published only if the name is free. Cancellation and errors can leave completed files or empty directories. A sudden power loss can leave a hidden temporary file. The app does not clean unrelated files.
- A metadata correction writes a separate FLAC to a folder you select outside this library. A temporary copy on the Mac is decoded to check sample identity. Existing metadata is retained. Crate cannot replace an invalid picture block or recover missing audio. Artwork must be supplied by you.
- macOS and other applications can write their own hidden metadata on mounted volumes. Keep backups and eject safely.

## Optional external services

The core scanner, presets, artist filters, audio similarities and export work offline. Apple Foundation Models can interpret a brief and available genre names or suggest artists locally on a supported device. Suggestions may be inaccurate.

**Search Apple** sends the artist text, chosen region and catalogue parameters to Apple's search service. Apple hosts the associated thumbnails. Queries are cached in memory for this session. **Find CD** and **Find lossless** open a Google search in the default browser using the selected artist and album. External services receive normal network information. No song files or full library listing accompany these requests.

Avoid publishing raw logs, local paths, personal playlists or real covers. Use the [security reporting process](../SECURITY.md) for suspected unintended disclosure.
