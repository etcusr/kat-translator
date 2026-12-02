# Public source snapshot integrity

This publication aggregates the reviewed committed source into a new snapshot based on the previous public main revision. It does not publish the intervening private development history or change the preserved source repository. Source publication alone does not establish a successful build, upload, App Review submission or release.

The [redaction manifest](source-snapshot-2026-12-02.redactions.json) records the source revision, omitted session documents and every editorial or portability derivative, with original and public byte counts and SHA-256 values. Original committed blobs remain preserved privately.

Four session continuation/resumption documents and their document-generation template are excluded. Public navigation is updated. The research checkpoint retains technical decisions and links to the current verified state. Historical references to excluded documents in frozen evidence remain as provenance, not links to publicly available payloads.

The frozen llama input manifest has one explicit privacy transformation: its 37 origin fields replace the private repository prefix with `<REPO>`. Artifact hashes, sizes and all other parsed values are unchanged. Its historical evidence index is preserved verbatim and therefore describes the original private bytes; the public derivative has the separate hash recorded here. Do not report the derivative as byte-identical to that historical index.

Two opt-in test/research helpers now resolve the current user's home directory instead of embedding a private absolute home path. This portability change does not alter production application code. Measured translation outputs and numerical results remain unchanged. Redacted frozen source snapshots and logs are individually identified as public derivatives in the manifest. Third-party attribution and public upstream examples are preserved.

The snapshot also records candidate iOS 1.2.1 (76) and Mac App Store 1.2.0 (80), the saved localized release notes, and the [dated preparation state](apple-optimization-update-2026-12-02.md). Only the iOS source Info.plist version fields change; direct Mac remains 0.7.0 (69), with the Store version supplied by a separate generated overlay. The manifest distinguishes source derivatives from newly added publication documents. E11 and release acceptance remain incomplete at this checkpoint.

## Additional machine metadata redaction

A later privacy review found machine metadata missed by the first literal-path scan: 288 home-based paths encoded with escaped JSON separators across an observer config and nine logs, a local hostname in 15 files (18 occurrences), and per-user cache prefixes in three build logs (12 occurrences). These are now explicit public derivatives. JSON changes are restricted to the listed identity/path pointers; all other parsed values, measured texts and numerical results are preserved. Generic `/tmp` product staging paths and upstream examples are retained.

Original frozen blobs remain preserved privately. Historical evidence indexes retain their original expected hashes and therefore must not be used to claim that these redacted public bytes are identical to the originals. The manifest records both original and public hashes, the prior public revision, replacement counts and JSON pointers or original line numbers. Hostname checks in reproduced source snapshots remain guards using a redacted literal; they have not been disabled. A public working-tree cleanup alone does not remove any earlier public Git object or hosted cache.

The follow-up scan covers decoded JSON values and embedded log text, with bounded repeated decoding of slash/backslash escapes, Unicode/hex escapes and URL percent encodings. Each edited log records exact original line numbers and replacement counts; substitutions remove only the owner home prefix and retain the remaining content.

## Release-status follow-up

The [release report](apple-optimization-update-2026-12-02.md) and paired current-state pages now record verified local packages and uploads, both successful submissions and their Waiting for Review status, and the previously saved availability/age-questionnaire changes. Their updated hashes are recorded in the manifest while original source and evidence hashes remain preserved. This documentation update changes no application code or measured benchmark results and does not complete the outstanding E11 acceptance gates.
