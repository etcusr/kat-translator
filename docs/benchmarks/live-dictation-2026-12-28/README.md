# Translation during dictation

**English** · [Русский](README.ru.md)

The Android keyboard supports translation during dictation from [0.8.3 (43)](../../publication/android-0.8.3-2026-12-29.md). At the time of this test, the published iOS 1.6.5 (154) and Android 0.8.2 (42) builds translated after Stop.

## How to use it

- **iPhone, iOS 26 or later.** Open the keyboard in a chat, run Kat-chat and speak Russian. When Kat records, the card shows recent words and translations of completed phrases. Tap **Stop**, choose the language to copy and paste into the chat. If Shortcuts records instead, Kat receives the file only after you stop. Kat-RU still skips translation.
- **Android.** Tap the microphone on the Kat keyboard. The text and translation appear as each phrase is ready. Tap **Stop**, then tap either result to insert the complete text into the editor. Cancel preserves your draft.

Both platforms accept up to ten minutes of audio. Choose the speech model in Kat. On iPhone, translating replies requires the VoxNexus pack. Background recording on iPhone requires microphone access and Live Activities. Your installed languages and models are preserved.

## Processing

Kat looks for a pause in speech. During continuous speech it limits each section to about twenty seconds. A single worker recognizes and translates sections in order. When you stop recording, it finishes the current phrase, drains any queue and processes the remaining audio. This can take time on a slower model. Draft words can change. Only finished phrases enter the reply. If translation fails, you can still select the original.

## Checks

Tests used synthetic Russian speech and local models without accessing a phone microphone or personal messages.

- **Android 16, TinyASR and VoxNexus.** All 15 translations appeared before Stop in a 77-second replay. Choosing English inserted all 638 characters into the test editor. Cancelling after two translations left the draft unchanged. In a ten-minute accelerated replay, capture stopped at 9,600,000 samples. Checking all 205 phrases revealed a repeated fragment at one boundary. We verified the fix on a separate 46-second excerpt containing the same boundary. A separate 39-second continuous sample preserved the sentence across a forced split and an intentional repetition.
- **iOS 27.2 Simulator, TinyASR and VoxNexus.** In an accelerated ten-minute replay, 87 of 89 sections completed before the automatic stop. The last two took 0.78 seconds. We checked all 9,600,000 samples and the order and count of the 205 phrase markers in both texts. Cancellation returned no value. The tests inspected the returned strings without sending anything to a messenger.
- **Whisper Q8 on iOS.** In a 77-second replay, five out of six sections were processed before Stop and the last took 5.57 seconds. Both texts contained all 15 phrase markers. Kat can restore a missing period at a pause between sections. Punctuation inside a section can still be incomplete.
- **Automated checks.** Android passed 328 tests with 4 skipped. Apple checks passed 9 tests for segment boundaries and text joining, plus 18 checks covering integration, shortcuts, documentation and typography. Checked 1,002 localization entries in four languages.

Speed and available memory may differ on physical phones. Recognition speed depends on the selected model. The accelerated ten-minute tests check completeness. They do not measure microphone latency.
