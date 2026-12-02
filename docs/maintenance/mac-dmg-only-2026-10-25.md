# DMG-only Mac distribution — 25 October 2026

Direct Mac packaging now emits a DMG and its SHA-256 checksum file for both modern and macOS 15–26 profiles. ZIP generation was removed from `scripts/package-macos.sh`; signing, bundle audits, DMG creation and the App Store package are unchanged.

Removed four ignored ZIP packages from `dist/macos`: modern builds 68/69 and compatible builds 61/69. Each matching DMG was verified against its existing SHA-256 list before deletion. Updated those four local checksum lists to contain only the retained DMG. Store packages, models, installed applications and unrelated Android changes were not modified.

Removed ZIP file sizes total 1,873,857,758 bytes; measured available disk space increased by 1,638,400,000 bytes (about 1.64 GB). All four DMGs remain. The private file/hash inventory is `.build/mac-dmg-only-2026-10-25/result.json`.

Validation: shell syntax passed; documentation parity and existing Mac profile-guard tests passed (4 tests). No new package was built or installed because the change only removes the ZIP step and its checksum entry. No Store action or push was performed.
