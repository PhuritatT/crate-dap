# Starter tasks

These are suggested contribution scopes. Check for an existing report or ask in a new issue before starting substantial work. Link your evidence to the relevant report.

| Task | Scope | Acceptance |
| --- | --- | --- |
| Generic folder verification | Disposable `Music/` fixture on macOS | Record a complete scan, preview, export and repeat-export report with fictional paths and exact commit. |
| R1 stock verification | Existing R1 stock firmware | Record player import and playback after safe eject; include firmware version and observed failures. |
| Sonix verification | Existing R1 with Sonix | Record playlist discovery, rescan steps and fixture playback; include Sonix version. |
| CompasOS verification | Existing R1 with CompasOS | Record build, player version, import result and fixture playback. |
| Multilingual fixture | Thai, Japanese, accent marks and spaces in fictional filenames and tags | Add a minimal reusable fixture or test that records expected handling and can run without licensed music. |
| Export conflict | Repeat export to an existing output in a disposable folder | Verify preview, cancellation and conflict handling; preserve original bytes until intentional confirmation. |
| Duplicate shuffle regression | Synthetic duplicate file/metadata pairs | Document the intended duplicate rule from the current app and add a deterministic reproducible case for a reported failure. |

See the [compatibility guide](compatibility.md), [contributor guide](../CONTRIBUTING.md) and [maintainer guide](maintaining.md) for reporting and review details.
