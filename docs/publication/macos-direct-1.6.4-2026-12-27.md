# Kat translator — macOS Direct 1.6.4 (139)

[Download ZIP](https://github.com/etcusr/kat-translator/releases/download/macos-v1.6.4/Kat-translator-1.6.4-build139-mac-arm64.zip) · [Release](https://github.com/etcusr/kat-translator/releases/tag/macos-v1.6.4) · Apple Silicon · macOS 27+

Kat closes Settings when you click Install and Relaunch. When upgrading from build 137 or 138, close Settings manually.

If you already pressed the button in build 137 or 138, close Settings to let the installation finish. The download stays available. In build 139, choosing Later keeps Settings open. Finish file dialogs yourself before the app quits.

With Settings open, a separate app using the same Sparkle controller updated and relaunched on M3 Pro and M1 Max. The menu path also passed on M3 Pro. A test preference and the automatic check opt-out survived. OfflineCore had 566 passes, 3 skips and no failures.

Developer ID and Apple notarization are verified. The extracted ZIP passed Gatekeeper, code signature and protected storage checks. Sparkle signatures for the archive and feed were verified. This release is for direct installation from the website.

Build ID `mac-ffd165baea67af58` · ZIP 633 628 702 B · SHA-256 `a9c1f65eb333792f4dc8d2c4f0e50e38b970a8a82d471ef6554e8ad15bbd6545`

`KAT_MAC_DIRECT_UPDATES=1` · `KAT_MAC_PROVISIONED_DIRECT=1` · `KAT_MAC_DIRECT_UPDATE_VERSION=1.6.4` · `KAT_MAC_DIRECT_UPDATE_BUILD=139`
