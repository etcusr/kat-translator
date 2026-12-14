#include "whisper.h"

#if __has_include(<tinyasr.h>)
#include <tinyasr.h>
#include <stdbool.h>
#include <zlib.h>

// The caller supplies a fixed output size from the pinned pack manifest.
static inline bool kat_tiny_inflate(const void *src, size_t count, void *dst, size_t size) {
    if (!src || !dst || count > UINT32_MAX || size > UINT32_MAX) return false;
    z_stream z = {0};
    z.next_in = (Bytef *)src;
    z.avail_in = (uInt)count;
    z.next_out = (Bytef *)dst;
    z.avail_out = (uInt)size;
    if (inflateInit2(&z, MAX_WBITS + 16) != Z_OK) return false;
    int rc = inflate(&z, Z_FINISH);
    bool ok = rc == Z_STREAM_END && z.total_out == size && z.total_in == count;
    inflateEnd(&z);
    return ok;
}
#endif
#include "../../native/app/ASR/WhisperCancellation.h"

#include "TranslationRuntime.h"
#include "../../native/app/Speech/SpeechRuntime.h"

#include "../../native/app/Camera/OCRRuntime.h"
#include "../../native/app/Diagnostics/DeviceProbe.h"

#include "../../native/app/Speech/WayuSpeechRuntime.h"
#include "../../native/app/Speech/WayuFrontend.h"

#include <OmniVoiceRuntime/omnivoice.h>
#include <OpusRuntime/OpusRuntime.h>

#if defined(OT_MACOS)
#include "../../native/app/Translation/MLXRuntime.h"
#endif
