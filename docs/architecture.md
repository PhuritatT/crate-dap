# How Crate handles a library

The app is a single Swift executable. Start from [Studio](../Sources/Crate/Crate.swift) and [MixEditor](../Sources/Crate/MixEditor.swift) to follow a user action. Indexing, audio work and copying run away from the main actor. The UI receives progress, a preview or a result.

## Scan

1. [SafePaths](../Sources/Crate/SafePaths.swift) records the directory and filesystem identities for a selected root and its Music folder. A different identity or an offline path stops a card operation. Choose the folder again if a remounted card appears offline.
2. [Storage](../Sources/Crate/LibraryIndex.swift) enumerates ordinary FLACs, skipping hidden items and links. An incremental scan can reuse a row based on file identity, size and timestamps. Use **Verify all audio** for a fresh decode. A failed or empty scan preserves the previous index. Individual failures appear in the report when other tracks succeed.
3. [FLACReader](../Sources/Crate/FLACReader.swift) reads bounded native FLAC metadata, including Vorbis comments and a decodable embedded picture. [AudioAnalysis](../Sources/Crate/AudioAnalysis.swift) streams Core Audio samples into a frame counter, a FLAC MD5 integrity check when available and a SHA-256 identity including sample rate, channels and bit depth. A missing embedded checksum is reported separately. Decoding cannot prove a track was never transcoded.
4. The index stores three measurements per track. The mix engine compares percentile ranks for RMS level, the relative change between adjacent samples and short-window level variation. A seed track also adds a genre preference. Repeating the last artist carries a small penalty. Sorting, filtering and removing a song from a mix only change the preview.

## Duplicate decisions

Identical decoded audio in the same format is an exact match even if tags differ. For near matches Crate requires actual title and artist fields, folds width and case, normalizes whitespace and common mastering suffixes, checks artist, title and version markers, then allows a two-second difference in whole-second durations. Digital sources rank ahead of vinyl labels. Bit depth, sample rate, metadata completeness and path break ties. The signal is a heuristic. Alternate edits can match and near-identical recordings can differ. Import skips exact matches only.

## Writes

[ImportPlan](../Sources/Crate/ImportPlan.swift) checks a fingerprint of the sorted FLAC paths and file stamps before preview and before copying. Added, removed or changed tracks require a rescan. During copying it verifies each source file’s stamp and digest. Playlist exports use relative paths with LF line endings. A card export always carries the selected library identity through to the writer. If its path changes, export fails. A separate local copy must go outside the library. The shared writer checks a private sibling and uses an exclusive rename on the destination volume. Unsupported filesystem operations surface an error. Treat a removable drive as a single-writer resource while using Crate.

[FLACRepair](../Sources/Crate/FLACRepair.swift) preserves other blocks and audio frames, adding missing nonblank fields and a supplied cover when possible. [MetadataCopy](../Sources/Crate/MetadataCopy.swift) verifies the resulting decoded identity before creating a separate file. A corrected copy with the same audio will be recognized as a duplicate on import.

## Test boundaries

The [test runner](../Tests/CrateTests/Runner.swift) exercises the scanner, cache, transfer, editor and native views. Catalogue tests intercept their own requests. The suite uses deterministic built-in mood rules and does not require a provisioned Apple Intelligence model. The UI checks produce screenshots for human inspection. They do not interact with system file panels, confirm actual player playback, or test physical disconnection during a write.
