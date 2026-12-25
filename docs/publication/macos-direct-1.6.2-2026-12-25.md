# Kat translator — macOS Direct 1.6.2 (137)

[Download ZIP](https://github.com/etcusr/kat-translator/releases/download/macos-v1.6.2/Kat-translator-1.6.2-build137-mac-arm64.zip) · [Release](https://github.com/etcusr/kat-translator/releases/tag/macos-v1.6.2). Apple Silicon, macOS 27+.

Update from Kat using Check for Updates, or quit Kat, expand the official ZIP and replace only the application in Applications. Do not remove settings, models or history or disable Gatekeeper. Sign in normally if prompted.

- Fixed ChatGPT sign-in in Direct using an authorized, app-specific Data Protection Keychain group.
- Installed models are prepared automatically on foreground or first request. Memory-saving mode still releases models when appropriate.
- Model quality/speed testing is only available in Quick Setup. Auto uses cached compatible results or verified defaults.
- Update checking is available in About.

Developer ID signed, notarized and stapled; corrected the Direct sign-in entitlement/profile and verified isolated protected storage across relaunch. Installed model preparation is automatic; performance tests are explicit in Quick Setup. No customer account was accessed.

Build ID: mac-40e83143988ec517. 561 OfflineCore tests, 0 failures, 3 previous skips; macOS and iOS compilation passed. The exact extracted published archive passed Apple security checks and synthetic protected-storage acceptance; production account login was not tested. Source build options: KAT_MAC_DIRECT_UPDATES=1, KAT_MAC_PROVISIONED_DIRECT=1, KAT_MAC_DIRECT_UPDATE_VERSION=1.6.2, KAT_MAC_DIRECT_UPDATE_BUILD=137. Use a valid universal Developer ID provisioning profile.

ZIP size: 633622840 bytes. SHA-256: `0562a13d6f113a541fc3a86084eba5c433a45cce2b93852734f6305abf99205f`.
