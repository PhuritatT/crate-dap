# Maintaining Crate

This guide defines a review process for proposed changes and device evidence.

## Triage and review

1. Review public reports for private paths, serial numbers, real library listings or suspected vulnerabilities. Ask the reporter to redact sensitive material. Follow the [security policy](../SECURITY.md) for sensitive reports.
2. Ask for exact release or commit, macOS version, filesystem, device firmware, minimal fixture and reproduction steps as appropriate. Reproduce the issue in a disposable folder before changing behavior. Record the result and any limitations in the issue. Link related reports when the underlying failures match.
3. Give a contributor a clear acceptance condition and boundaries. Review the smallest change that addresses the issue. For changes to disk access, playlist paths, metadata parsing or duplicate handling, review malformed input, failed operations, cancellation and Unicode. Confirm that writes match the preview, and that an existing output is never silently overwritten.
4. At the proposed merge commit or PR tip, run `swift build -j 2` and `./Scripts/test.sh` on macOS. Record the tested SHA, results, and any skipped checks. Inspect the diff for unrelated edits and private data. Check the native UI locally for user-visible changes.
5. Seek maintainer review and address actionable feedback before merging. Each review should identify its tested conditions and distinguish source inspection, local tests and actual player verification. Device-dependent changes need evidence on affected targets or a clearly documented compatibility limitation.

## Compatibility evidence

Update the [verification ledger](compatibility.md#verification-ledger-template) using reports with sufficient reproduction details and privacy-safe evidence. Track the exact conditions and separate tests for scan, preview, export, import and playback. Keep failed and untested steps visible. If a release changes relevant behavior, recheck before presenting a previous result as current compatibility.

## Preparing a release

- Verify a clean build, tests, and representative manual workflows at the release commit. Confirm the package opens on the supported macOS version and that scanning and export work against a disposable Music folder.
- Keep release notes tied to the reviewed changes. Mention device compatibility results and known limits specific to the release. A new release or successful build alone does not establish player compatibility.
- If downloadable builds are published, state the exact release or commit, supported macOS requirement and architecture, asset names, and any available checksums. Check downloaded artifacts against their published checksum where available. Clearly state whether signing and notarization have been verified.
- Treat any download as unverified until it can be associated with the intended release and its signature or checksum checked where provided. Offer source-build instructions in the [contributor guide](../CONTRIBUTING.md#get-started). Do not recommend bypassing macOS security checks. If macOS blocks a build, report the signing or packaging problem.
