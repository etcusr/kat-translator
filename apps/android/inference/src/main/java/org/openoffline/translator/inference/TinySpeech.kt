package org.openoffline.translator.inference

import java.io.File
import java.security.MessageDigest
import java.util.Locale
import org.json.JSONArray

/** IDs, exact compressed and expanded lengths and digests match OfflineCore.TinyASRPack. */
enum class TinySpeechPack(val slug: String, val bytes: Long, val expandedBytes: Int, val sha256: String) {
    EAST("en-ru-uk", 33400935, 38257705, "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53"),
    LATIN("en-es-it-pt", 32201841, 36923569, "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20"),
    WEST("fr-de", 32274593, 37013290, "bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226"),
    CENTRAL("pl-cs-sk", 31813790, 39697123, "571550b959e5214de3d8426db75cf108eda63bb532795200c32f0838fbb91849"),
    STEPPE("kk-ky", 37758501, 42249396, "9c24610d0ca9d413e818aadb44b9b0c478e5b8ed8dda276ebc942b4b1b5d02fe"),
    ARABIC("ar", 31288207, 47732701, "5fe1ead077de58c3ad899b9ca8f25bf64797872ca8f8a380d41a8ed927e8cbb4"),
    BALKAN("bg-sr-hr-bs-sl-mk", 36792926, 41178617, "633afa5ce0d5f8395bf340c40d74135e8c688e9039d7a29b2f3793ceb1fe55a9"),
    GREEK("el", 35845004, 40113843, "d3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361"),
    PERSIAN("en-fa", 30111631, 34619127, "026ec5da9f9eede7619f2c18e1fe2766a389dd6368f998572d2edc7cb9e36411"),
    KHMER("en-km", 30127841, 34618350, "3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590"),
    INDIC("gu-bn-pa-si-or-as", 38290793, 42788832, "5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d"),
    HEBREW("he", 37799563, 42249722, "dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365"),
    HINDI("hi-mr-ur", 31845599, 42916681, "5f537351717b1770462a9d5b5c073e02a8f861b7610afcf517f7b7127cff3840"),
    URALIC("hu-fi-et", 37774766, 42240304, "1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353"),
    MALAY("id-ms", 31307751, 37020915, "6182c427226c7ac59e92690fb86cde8414eba8ecb41af1d048bfb19d0e552756"),
    JAPANESE("ja", 38764152, 43302166, "a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7"),
    CAUCASUS("ka-hy", 36813389, 41183471, "28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b"),
    KOREAN("ko", 37771646, 42241406, "90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0"),
    KURDISH("ku", 36824880, 41178335, "01b0e37117b6f226abdae3251ce822bee8b8712c7da948efef850e506589ad92"),
    BALTIC("lt-lv", 36807639, 41175992, "908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991"),
    MONGOLIAN("mn", 36715471, 41184009, "4ad0c074a4996f2e7de27a96504b5967fb53dc218b1c701c7c7b34d87f50f295"),
    BURMESE("my", 35838550, 40117529, "d0deec7b8c745e5f66424c3b98e745d300b0c5f881372a040216dfcbdffda7ce"),
    GERMANIC("nl-sv-no-da-is-af", 38278216, 42774575, "f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234"),
    ROMANIAN("ro-sq", 36809390, 41175750, "3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91"),
    DRAVIDIAN("ta-te-kn-ml", 38749394, 43324246, "650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853"),
    TAJIK("tg", 36748510, 41182427, "70b151607b2b147cbc57ef090e41d405efb3c267391cea839e61987c9772ded9"),
    THAI("th-lo", 36804890, 41183271, "eb8454822468b5d6b84846cd51ad92b1714278d435cefb818f8b43de68916e5c"),
    TURKISH("tr-az", 31313514, 37020527, "84120b4649fa4d0d44888ef149d03cac9e4cdfd895d3dd17739f07cc63c85f67"),
    TATAR("tt-ba", 37754690, 42248672, "ef115fb5378a2dfed47504c39383fb64a57561fdc417044e1732a2959b7feb7c"),
    UZBEK("uz", 34192850, 39151265, "525696fb30a35ca5adb5615faec55553f451b9c2aa5401b33fa15bec2ae833b6"),
    VIETNAMESE("vi", 36794081, 41179177, "3181dd5e2382c447fb09e204b90dd43f5cf93d44dab32ee20bb2b162cee139bb"),
    CANTONESE("yue", 39728127, 44359429, "8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e"),
    CHINESE("zh", 37248441, 49852403, "5c381dab6ed388ac485c957835e3fe0d67edaebf00c98163b0666dabab478eea");

    val modelRevision get() = when (this) {
        EAST, LATIN, WEST, CENTRAL, STEPPE -> REVISION
        else -> "525b2b7746dc7d08d89227741956cae111c31232"
    }
    val id = "asr-tinyasr-$slug-v8"
    // The filenames omit several scripts, dialects and the English decoder in uz.
    val languages = slug.split("-").toSet() + when (slug) {
        "ar" -> setOf("arz", "ary", "apc")
        "bg-sr-hr-bs-sl-mk" -> setOf("sr-Latn")
        "nl-sv-no-da-is-af" -> setOf("nn")
        "ku" -> setOf("ckb")
        "uz" -> setOf("uz-Cyrl", "en")
        else -> emptySet()
    }
    val title = "tinyasr · " + languages.joinToString(" / ") { it.uppercase(Locale.ROOT) }
    val url get() = "https://raw.githubusercontent.com/dkaraush/tinyasr/$modelRevision/models/$slug.tzf.gz"

    /** Unknown codes are ignored by the native decoder. Require an exact match. */
    fun decoderCode(language: String): String {
        require(language in languages)
        return when (language) {
            "zh" -> "zh-Hans"
            "ku" -> "kmr"
            "no" -> "no-Bokmål"
            "nn" -> "no-Nynorsk"
            "uz" -> "uz-Latn"
            "sr-Latn" -> "sr_latn"
            "arz" -> "ar-EG"
            "ary" -> "ar-MA"
            "apc" -> "ar-Levantine"
            else -> language
        }
    }

    companion object {
        const val REVISION = "70ba462fabf7683f1da0252f8223a94396aca4f6"
        const val VAD = "tinyasr-vad.onnx"
        fun fromId(id: String) = entries.single { it.id == id }
    }
}

// Pad in memory without delaying recording or editing saved audio.
internal fun tinySpeechInput(samples: FloatArray, compactEnglish: Boolean, recoverOnset: Boolean = false): FloatArray {
    val shortEnglish = compactEnglish && samples.size <= 30 * 16000
    val lead = if (shortEnglish && recoverOnset) 6400 else 4800
    val tail = if (shortEnglish) 4800 else 0
    return FloatArray(lead + samples.size + tail).also { samples.copyInto(it, destinationOffset = lead) }
}

internal data class TinyDraft(val text: String, val firstWordSeconds: Double) {
    // Word timestamps include 300 ms of silence. Require a gap of at least 900 ms in
    // the actual recording and sustained signal in the first 400 ms, not a transient.
    fun missedOnset(samples: FloatArray): Boolean {
        if (samples.size !in 16000..30 * 16000 || !firstWordSeconds.isFinite() ||
            firstWordSeconds < 1.2 || firstWordSeconds > samples.size / 16000.0 + .3) return false
        var active = 0
        for (window in 0 until 20) {
            var energy = 0f
            for (i in window * 320 until (window + 1) * 320) energy += samples[i] * samples[i]
            if (energy >= 320 * .01f * .01f && ++active >= 8) return true
        }
        return false
    }

    // Only accept an earlier reading if it adds words and preserves the recognized ending.
    fun withRecoveredStart(other: TinyDraft): TinyDraft {
        if (!other.firstWordSeconds.isFinite() || other.firstWordSeconds < 0 ||
            other.firstWordSeconds + .4 > firstWordSeconds || other.text.isBlank()) return this
        val tokens = Regex("[\\p{L}\\p{N}]+")
        fun words(input: String) = tokens.findAll(input.lowercase(Locale.ROOT)).map { it.value }.toList()
        val before = words(text)
        val after = words(other.text)
        if (before.size < 2 || after.size <= before.size || before.takeLast(2) != after.takeLast(2)) return this
        return other
    }
}

private object TinyNative {
    init { System.loadLibrary("kat_media") }
    external fun load(path: String, expandedBytes: Int, vad: ByteArray): Long
    external fun release(model: Long)
    external fun begin(model: Long, samples: FloatArray, language: String, beam: Int): Long
    external fun next(file: Long): ByteArray?
    external fun end(file: Long)
}

/** Access is serialized by OfflineMedia, including teardown and switching recognition engines. */
internal class TinySpeech : AutoCloseable {
    private val cache = NativeModelCache { TinyNative.release(it) }
    val loads get() = cache.loads
    var loaded = false
        private set

    private fun ByteArray.hex() = joinToString("") { "%02x".format(Locale.ROOT, it) }

    fun prepare(pack: TinySpeechPack, path: String, detector: () -> ByteArray, guard: () -> Unit): Long {
        guard()
        val file = File(path)
        require(file.isFile && file.length() == pack.bytes)
        val key = "${pack.id}:${file.canonicalPath}:${file.length()}:${file.lastModified()}"
        val handle = cache.acquire(key) {
            loaded = false
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buffer = ByteArray(128 * 1024)
                while (true) {
                    guard()
                    val n = input.read(buffer)
                    if (n == -1) break
                    digest.update(buffer, 0, n)
                }
            }
            check(digest.digest().hex() == pack.sha256) { "Incorrect tinyasr model" }
            val vad = detector()
            check(digest.digest(vad).hex() == "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31") {
                "Incorrect tinyasr detector"
            }
            guard()
            TinyNative.load(file.absolutePath, pack.expandedBytes, vad)
        }
        loaded = true
        guard()
        return handle
    }

    fun transcribe(pack: TinySpeechPack, path: String, detector: () -> ByteArray, samples: FloatArray,
                   language: String, guard: () -> Unit): String {
        require(language in pack.languages && samples.isNotEmpty())
        val model = prepare(pack, path, detector, guard)
        val compactEnglish = pack == TinySpeechPack.EAST && language == "en"
        fun run(recover: Boolean): TinyDraft {
            guard()
            return decode(model, tinySpeechInput(samples, compactEnglish, recover), pack.decoderCode(language),
                if (compactEnglish) 3 else 4, guard)
        }
        val first = run(false)
        if (first.text.isBlank()) throw NoSpeechDetected()
        if (!compactEnglish || !first.missedOnset(samples)) return first.text
        return first.withRecoveredStart(run(true)).text
    }

    private fun decode(model: Long, pcm: FloatArray, language: String, beam: Int, guard: () -> Unit): TinyDraft {
        val file = TinyNative.begin(model, pcm, language, beam)
        check(file != 0L) { "Could not start tinyasr" }
        val text = StringBuilder()
        var onset = Double.NaN
        try {
            while (true) {
                guard()
                val block = TinyNative.next(file) ?: break
                guard()
                val words = JSONArray(block.toString(Charsets.UTF_8))
                for (i in 0 until words.length()) {
                    val word = words.getJSONObject(i)
                    if (text.isEmpty()) onset = word.optDouble("start", Double.NaN)
                    if (text.isNotEmpty() && !word.optBoolean("join", false)) text.append(' ')
                    text.append(word.getString("text"))
                }
            }
            guard()
            return TinyDraft(text.toString().trim(), onset)
        } finally {
            TinyNative.end(file)
        }
    }

    override fun close() { cache.close(); loaded = false }
}
