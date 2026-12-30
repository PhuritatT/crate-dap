# Device and folder compatibility

Crate targets local FLAC libraries in a selected root containing a `Music/` folder. Playback compatibility depends on the target firmware's handling of `.m3u8`, especially path syntax and Unicode. The following list is a verification matrix. No hardware or live player results are claimed here.

| Target | Verification status | Setup |
| --- | --- | --- |
| Generic local folder | Scan, import and export tested locally | [Generic folder](#generic-folder) |
| HiBy R1 stock firmware | Hardware unverified | [R1 stock](#r1-stock) |
| R1 with Sonix | Hardware unverified | [R1 with Sonix](#r1-with-sonix) |
| R1 with CompasOS | Hardware unverified | [R1 with CompasOS](#r1-with-compasos) |

## Shared verification procedure

- Record the exact Crate commit or release, macOS version, firmware/OS and player version when applicable, and filesystem. Keep a backup and a small test library before using a removable card.
- Select a disposable root containing `Music/` with at least two playable FLAC tracks and representative metadata. Include a duplicate, a missing tag, a nested directory, and Unicode or space-containing paths. Use your own audio or generated samples.
- Scan, filter the fixtures, try the mix and shuffle controls, and inspect the metadata check. Record the selected files, duplicate behavior and any errors. Check that the source files were not changed by scanning or previewing.
- Preview an `.m3u8` export and confirm it only when the destination is correct. Open the exported playlist as text. Verify which playlist paths refer to which files, and check UTF-8 names. Repeat with the same destination and record how Crate handles an existing file. Preserve the original on-disk state unless you explicitly choose a change.
- For a card, safely eject it from macOS before removing it. Reinsert it into the DAP, rescan or refresh its library if supported, load the exported playlist, and attempt playback of all fixture entries. Report missing tracks, parse errors, incorrect ordering, and Unicode failures. An unsupported feature or unattempted action belongs in the report.

Share evidence through the device verification issue form. Record separate results for scanning, preview, export, playlist import and playback because each can succeed independently.

## Generic folder

Make a temporary root with a `Music/` subdirectory. Select the root in Crate and follow the shared procedure. Keep exports inside the disposable test area where possible. Inspect the resulting file and resolve the playlist entries against their actual locations. If you test a separate local player, record its name and version. Otherwise report playback as untested.

## R1 stock

Connect a backed-up card containing the `Music/` fixture. Record the exact stock firmware version shown on the R1. Select the mounted card root in Crate and run the shared procedure. After safe eject, use the stock firmware's available library refresh and playlist controls. Record the steps used to find the playlist or report that it was undiscoverable. Compare playable tracks to the Crate preview.

## R1 with Sonix

Use an R1 already running Sonix. Record the Sonix version and any separate playback software version shown by the device. Follow the shared procedure with a backed-up card, then safely eject and use Sonix's available library rescan and playlist controls. Compare track counts and attempt playback in Sonix. Record how the playlist was discovered or why discovery failed. Results on stock firmware do not establish Sonix compatibility.

## R1 with CompasOS

Use an R1 already running CompasOS. Record the CompasOS build and the active player's version if available. Follow the shared procedure with a backed-up card. After safe eject, use that player's available scanning and playlist controls, then check discovery and playback. Record any player-specific path interpretation or required steps observed. Keep the result specific to the tested build.

These procedures do not require changing a device's firmware. If a step is unavailable on the installed build, record it as untested with the reason.

## Verification ledger template

Copy a row for each actual attempt. Link a public report with privacy-scrubbed evidence and record a date and version so others can reproduce it. A verified result applies only to the conditions recorded in the row.

| Evidence reference | Date | Crate version or commit | macOS | Device / OS / player | Filesystem | Scan / preview | Export / import | Playback | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| [Local regression checks](../Tests/CrateTests/StorageTests.swift) and [editor checks](../Tests/CrateTests/EditorTests.swift) | 2026-12-23 UTC | 3.0.0 beta 1 | 27.0.1 arm64 | Disposable local folder | APFS | PASS | PASS | NOT RUN | Native silent FLACs, 16/24-bit at 44.1 kHz, Thai and Japanese filenames, existing destinations, integrity checks and offline index. No device connected for this test. |

Use `PASS`, `FAIL`, or `NOT TESTED` for each action. For failures, include steps and expected versus actual behavior. Replace private filenames, volume names, paths, account names and serial numbers with neutral fictional values. Do not include audio or original library listings.
