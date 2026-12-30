# Crate

**Build playlists for a portable music player on your Mac.** Keep a song on both a single and an album, hear one copy in shuffle, and keep live, acoustic and remix versions in the mix.

[Quick start ภาษาไทย](docs/quickstart-th.md) · [Compatibility](docs/compatibility.md) · [Contribute](CONTRIBUTING.md) · [Privacy](docs/privacy.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/studio-dark.png">
  <img src="docs/images/studio.png" alt="Crate showing an example playlist, Thai and Japanese song titles, album sleeves and artist filters">
</picture>

Crate is a native SwiftUI app for macOS 26 or later. This is the **3.0 beta** source tree. It reads native FLAC files and writes UTF-8 M3U8 playlists. A local folder works without a player. HiBy R1 is the first hardware target. Check the [verification ledger](docs/compatibility.md) for what has actually been tested.

## Try it

Use Xcode or the Command Line Tools with Swift 6.2 or later and a macOS 26 or newer SDK. From a checkout of this repository, run

```sh
./Scripts/build.sh
```

Open the `Crate.app` path printed on the final line. The script builds for your Mac and signs the local bundle ad hoc. An ad hoc build has no Developer ID signature or Apple notarization. The core has no third-party package dependencies, Python runtime, account or paid API key.

Choose **Try sample library** for 18 fictional songs and original illustrated covers. The sample contains no audio. Try **Quick mixes → Morning Chill** or enter `12 quiet songs for a rainy night`. You can experiment with filters and undo changes without a card. Export needs a real library.

## Make a playlist

1. Back up your card. Choose **Open library** and select a folder containing `Music/`, or select that `Music` folder itself. The first scan decodes each FLAC. The index and cover cache stay on your Mac.
2. Open **Library → Review files** for missing tags and covers, skipped items and alternate versions. **Make copy** fills blank fields or adds a JPEG or PNG you supply to a separate FLAC outside the library. The input stays unchanged. The output must be under 256 MiB.
3. Choose **Unique Songs** for the collection, or filter by artist, genre and title. Adjust energy, use **More like this** or try a morning or focus preset. Use a count from 1 to 5,000 or choose **All** for every match. Apply pending changes before export. **Shuffle order** rearranges the current selection. **New selection** runs the current settings again.
4. Click the playlist title to name it. **Export to card** checks file stamps and creates a new playlist in the selected root. **Save on Mac** creates a portable copy outside the selected library, even while the player is offline. Use a different name if a file exists. The app never replaces an existing playlist.
5. Put the playlist beside `Music/`. Eject the card in macOS before unplugging. Refresh the player library and check that the playlist opens in the expected order.

```text
Player/
├── Morning Chill.m3u8
└── Music/
    ├── Brass Orchard/Sidewalk Radio/Borrowed Hours.flac
    └── なみの窓/月の台所/青の切符.flac
```

Paths in the playlist start with `Music/`. Moving it into a subfolder can break those paths. The app prepares files and playlists and does not play audio or install firmware.

## Add music without copying the download folder

Use **Library → Preview import** and choose a separate folder. Review **New** and **Skipped** before choosing **Copy**. Crate checks native FLAC metadata and decodes audio. It compares embedded sample counts and FLAC checksums when supplied. File extensions alone cannot establish completeness or the recording's original quality.

The preview skips exact decoded copies, colliding names, unfinished downloads and invalid FLACs. Other formats, archives, sidecars and hidden files are left out. New files retain their source folder structure under `Music/`. If another app has changed the player’s FLAC files since your scan, choose **Check for changes** and preview again. Crate verifies staged bytes before publishing each copy. Stopping a batch keeps files that already completed. Rescan before retrying. macOS may add its own hidden filesystem metadata.

## How mixes work

- **Keep duplicates** includes every indexed file. **Unique Songs** first groups identical decoded audio with the same format. A second heuristic groups matching artist and title with similar durations, accounting for version markers and preferring digital over vinyl. Check **Other versions** if two recordings were grouped unexpectedly. No recording is removed.
- Crate ranks loudness, brightness and dynamic variation relative to your own library. These are estimates. Quick presets and common English, Thai and Japanese mood phrases work locally. A more complex prompt or an album reference can use Apple Intelligence on a supported Mac when enabled.
- **Discover** suggests nearby artists from your index. Optional **Search Apple** looks up a regional catalogue. The missing-album filter compares artist and album names and can miss alternate spellings or editions. Store links open searches for CDs or lossless files. Verify region, format and rights at the seller before buying.

See [data handling and limitations](docs/privacy.md) and [how the pipeline works](docs/architecture.md).

## Test and contribute

```sh
swift build -j 2
./Scripts/test.sh
```

The native test runner uses disposable directories, generated silence, fictional metadata, an intercepted catalogue session and offscreen SwiftUI windows. It requires a macOS GUI session. Find the LCOV report at `coverage/lcov.info` and screenshots in the printed test directory.

A useful first contribution is a reproducible [player verification](docs/compatibility.md#shared-verification-procedure). Other [starter tasks](docs/contributor-tasks.md) include Unicode filenames, unusual duplicate cases and export conflicts. Please use synthetic examples and keep your library private. See [CONTRIBUTING](CONTRIBUTING.md), [SECURITY](SECURITY.md) and [maintaining Crate](docs/maintaining.md).

## License

The original Crate code and documentation are available under the [MIT License](LICENSE). The sample uses fictional metadata and original vector designs. Software licensing grants no rights to music, cover art or catalogue information supplied by others. Crate is an independent project.
