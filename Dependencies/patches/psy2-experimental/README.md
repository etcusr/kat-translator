# Local experimental TranscribePsy2 runtime
Pinned QVAC Fabric Speech and ggml source inventories in this directory identify
the exact upstream revisions and SHA-256 payloads. Runtime modifications are in
runtime.patch (explicit Split15 sidecar and pre-entry cancellation) and KatPsy2.cpp.
Upstream code: https://github.com/tetherto/qvac-fabric-speech.cpp and
https://github.com/tetherto/qvac-ext-ggml. Preserve all upstream license notices.
The local build is deliberately not distributed by default. Verify the terms of
the specific model weights before redistribution. No model or binary is included.
