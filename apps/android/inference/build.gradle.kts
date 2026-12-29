plugins { id("com.android.library") }
android {
    namespace = "org.openoffline.translator.inference"
    compileSdk = 36
    ndkVersion = "28.2.13676358"
    defaultConfig {
        minSdk = 31
        ndk { abiFilters += "arm64-v8a" }
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        externalNativeBuild { cmake {
            arguments += listOf("-DANDROID_STL=c++_shared", "-DCMAKE_BUILD_TYPE=RelWithDebInfo")
            targets += listOf("kat_index", "kat_media")
        } }
    }
    externalNativeBuild { cmake { path = file("src/main/cpp/CMakeLists.txt"); version = "3.22.1" } }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
}
// With spaces in the checkout path AGP 9.2 reports no runtimeFiles for the
// imported CMake targets. Linkage succeeds but Android cannot load kat_media.
// Supply only those eight imports, leaving ordinary checkouts to CMake.
if (rootDir.absolutePath.any { it.isWhitespace() }) {
    val media = rootProject.file("../../.build/android-media")
    val imports = listOf(
        "jniLibs/arm64-v8a/libsherpa-onnx-c-api.so", "jniLibs/arm64-v8a/libonnxruntime.so",
        "whisper/libkat_whisper.so", "omnivoice/libkat_omnivoice.so",
        "python/prefix/lib/libpython3.14.so", "python/prefix/lib/libssl_python.so",
        "python/prefix/lib/libcrypto_python.so", "python/prefix/lib/libsqlite3_python.so"
    ).map { media.resolve(it) }
    val output = layout.buildDirectory.dir("generated/media-jni")
    val syncMediaImports = tasks.register<Sync>("syncMediaImports") {
        imports.forEach { inputs.file(it) }
        from(imports)
        into(output.map { it.dir("arm64-v8a") })
    }
    androidComponents.onVariants { variant ->
        variant.sources.jniLibs?.addStaticSourceDirectory(output.get().asFile.absolutePath)
    }
    tasks.named("preBuild") { dependsOn(syncMediaImports) }
}
androidComponents {
    onVariants { variant ->
        // Loaded only after a baseline HWCAP check; never a DT_NEEDED dependency.
        variant.sources.jniLibs?.addStaticSourceDirectory("../../../.build/android-media/whisper-optimized")
        // Explicit debug packaging only; no release or normal build contains the candidate.
        if (variant.buildType == "debug" && providers.gradleProperty("katWhisperEncoderExperiment").orNull == "true") {
            val dir = file("../../../.build/android-media/whisper-kai-experiment")
            check(dir.resolve("arm64-v8a/libkat_whisper_kai_arm82.so").isFile) { "Build the experimental native library first" }
            variant.sources.jniLibs?.addStaticSourceDirectory(dir.absolutePath)
        }
    }
}
dependencies {
    implementation("com.ibm.icu:icu4j:78.3")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250517")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
}

// Optional host-only JNI acceptance. Android builds use kat_media from the NDK.
tasks.withType<Test>().configureEach {
    System.getenv("KAT_TINYASR_HOST")?.let { dir ->
        systemProperty("java.library.path", dir)
        outputs.upToDateWhen { false }
    }
}
