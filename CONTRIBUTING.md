# Contributing to Crate

Crate is a local-first native macOS app for organizing FLAC files and preparing playlists for digital audio players (DAPs) and ordinary music folders. Contributions from people with different players, firmware, libraries, and languages are welcome.

## Get started

1. Read the [compatibility guide](docs/compatibility.md) and pick a device or a generic folder you can test safely.
2. Clone the repository and work on a branch in your own fork. See [starter tasks](docs/contributor-tasks.md) for small contributions.
3. With the Swift toolchain required by `Package.swift`, run these commands at the repository root on macOS.

   ```sh
   swift --version
   swift build -j 2
   ./Scripts/test.sh
   ```

4. Test using a disposable local directory such as `CrateFixture/Music/`, with sample FLAC files you own or generated for testing. Back up any card used for hardware verification. See the [verification procedure](docs/compatibility.md#shared-verification-procedure).
5. Open a pull request with a description of the change, expected behavior, and verification. Docs, translation review, and device reports follow the same evidence standards as code contributions.

## Reporting a problem

Use the bug report or device verification issue form. Include the Crate release or commit, macOS version, filesystem and device/firmware where relevant, minimal reproduction steps, expected and actual behavior, and whether anything changed on disk. Mark hardware checks you could not perform as untested. For a suspected security vulnerability, follow [SECURITY.md](SECURITY.md).

Create a small fixture with fictional names and paths when attaching examples. Strip personal filesystem paths, device serial numbers, account names, location metadata, and original album art from screenshots and logs. Do not upload copyrighted audio, card images, complete playlists, or library inventories. Use these fictional examples when comparing Unicode handling.

| Fixture path relative to the selected root | Example artist tag | Example album tag |
| --- | --- | --- |
| `Music/ดาวเหนือ/คืนสีคราม.flac` | ดาวเหนือ | คืนสีคราม |
| `Music/泥の星/夜の散歩.flac` | 泥の星 | 夜の散歩 |
| `Music/Étoile fictive/Café du matin.flac` | Étoile fictive | Café du matin |
| `Music/Imaginary Band/Track 01.flac` | Imaginary Band | Demo Album |

For duplicate tests, make a copy in another subfolder and document how the two files match or differ. Report only the fictional relative paths and relevant metadata.

## Patch expectations

- Keep each change focused and explain the user-visible behavior it addresses.
- Preserve local operation without telemetry and keep the audio files under the user's control. Exports and other writes must make the destination and proposed changes visible before confirmation. Never silently overwrite existing files.
- Cover new filtering, mixing, metadata checks, duplicate-aware shuffle, and playlist export behavior with reproducible fixtures and tests when applicable. Include failure cases such as a missing folder, an existing output, and a disconnected card if affected.
- Check that `.m3u8` paths, UTF-8 names, and line endings work on the reported target. A file exported successfully by macOS still requires playback verification on the player.
- Use the native macOS app's existing patterns. Discuss broad dependency, storage or workflow changes before starting a large implementation.
- Contribute code under the repository's MIT license. Confirm that you have the right to submit any material you include. Document applicable licenses for third-party material and obtain maintainer review before adding it.

For review criteria and release verification, see the [maintainer guide](docs/maintaining.md). Feedback on an untested device or a reproducible failure is useful even without a code fix.
