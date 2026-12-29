import java.io.ByteArrayOutputStream

plugins { id("com.android.application"); id("org.jetbrains.kotlin.plugin.compose") }
val acceptance = providers.gradleProperty("katAcceptance").orNull == "true"
val withVox = providers.gradleProperty("katVox").orNull == "true"
android {
    namespace = "org.openoffline.translator.android"
    compileSdk = 36
    defaultConfig {
        applicationId = "org.openoffline.translator.android"
        if (acceptance) applicationIdSuffix = ".acceptance"
        manifestPlaceholders["katLabel"] = if (acceptance) "Kat Acceptance" else "Kat translator"
        minSdk = 31; targetSdk = 36
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        versionCode = 43; versionName = "0.8.3"
        ndk { abiFilters += "arm64-v8a" }
    }
    if (withVox) {
        val vox = rootProject.file(providers.gradleProperty("katVoxRoot").orNull ?: "../../.build/android-vox")
        check(vox.resolve("libs/arm64-v8a/libkat_vox.so").isFile &&
            listOf("VoxNexus-MT-0.6B-Q4_0.gguf", "NOTICE", "LICENSE", "GEMMA_TERMS", "RUNTIME_LICENSE")
                .all { vox.resolve("assets/vox/$it").isFile }) { "Run scripts/android/setup-vox.sh before -PkatVox=true" }
        // An older JNI library can translate normally while silently dropping all previews.
        // Match the inference module's NDK and check the actual exported ABI before packaging.
        ndkVersion = "28.2.13676358"
        val ndkHome = androidComponents.sdkComponents.ndkDirectory
        val runtime = vox.resolve("libs/arm64-v8a/libkat_vox.so")
        val verifyVoxRuntime = tasks.register<Exec>("verifyVoxRuntime") {
            val exports = ByteArrayOutputStream()
            inputs.file(runtime)
            standardOutput = exports
            doFirst {
                val nm = ndkHome.get().asFile.resolve("toolchains/llvm/prebuilt").listFiles().orEmpty()
                    .flatMap { listOf(it.resolve("bin/llvm-nm"), it.resolve("bin/llvm-nm.exe")) }
                    .first { it.isFile }
                commandLine(nm.absolutePath, "-D", "--defined-only", "--just-symbol-name", runtime.absolutePath)
            }
            doLast {
                val names = exports.toString("UTF-8").lineSequence().toSet()
                for (method in listOf("open", "run", "runStream", "cancel", "close")) {
                    check("Java_org_openoffline_translator_inference_VoxNative_$method" in names) {
                        "Missing VoxNative.$method in $runtime. Rebuild with scripts/android/setup-vox.sh."
                    }
                }
            }
        }
        tasks.named("preBuild") { dependsOn(verifyVoxRuntime) }
        sourceSets["main"].assets.srcDir(vox.resolve("assets"))
        sourceSets["main"].jniLibs.srcDir(vox.resolve("libs"))
        androidResources.noCompress += "gguf"
    }
    sourceSets["main"].assets.srcDir("../../../assets/catalogs")
    sourceSets["main"].assets.srcDir("../../../assets/bundled/OCR")
    sourceSets["main"].assets.srcDir(layout.buildDirectory.dir("generated/shared-media-assets").get().asFile)
    sourceSets["androidTest"].assets.srcDir("../../../tests/fixtures/android")
    packaging { jniLibs { useLegacyPackaging = false } }
    buildFeatures { compose = true }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    buildTypes { release { isMinifyEnabled = false } }
}
val syncSharedMediaAssets by tasks.registering(Sync::class) {
    into(layout.buildDirectory.dir("generated/shared-media-assets"))
    from(rootProject.file("../../assets/bundled/espeak-ng-data")) { into("espeak-ng-data") }
    from(rootProject.file("../../assets/bundled/VoicePreviews")) { into("VoicePreviews") }
    from(rootProject.file("../../assets/bundled/ThirdPartyNotices.txt"))
    from(rootProject.file("../../shared/packages/OfflineCore/Sources/OfflineCore/Resources")) { include("EnglishPronunciation.tsv", "EnglishPronunciation-NOTICE.txt") }
    from(rootProject.file("../../.build/android-media/assets")) { include("wayu-runtime.zip", "wayu-runtime.sha256") }
    from(rootProject.file("../../Dependencies/build/speech/silero_vad.onnx"))
    from(rootProject.file("../../.build/android-tinyasr")) { include("tinyasr-vad.onnx", "TinyASR-Notices.txt") }
}
tasks.named("preBuild") { dependsOn(syncSharedMediaAssets) }
dependencies {
    // Models ship in the APK; first recognition works offline without Play Services downloads.
    implementation("com.google.mlkit:text-recognition:16.0.1")
    implementation("com.google.mlkit:text-recognition-chinese:16.0.1")
    implementation("com.google.mlkit:text-recognition-devanagari:16.0.1")
    implementation("com.google.mlkit:text-recognition-japanese:16.0.1")
    implementation("com.google.mlkit:text-recognition-korean:16.0.1")
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("org.apache.commons:commons-compress:1.28.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250517")
    implementation(project(":inference"))
    implementation(platform("androidx.compose:compose-bom:2026.03.00"))
    implementation("androidx.activity:activity-compose:1.12.4")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.10.0")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui-tooling-preview")
    androidTestImplementation(platform("androidx.compose:compose-bom:2026.03.00"))
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.test.espresso:espresso-core:3.7.0")
}
