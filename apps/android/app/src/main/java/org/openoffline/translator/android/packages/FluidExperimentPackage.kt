package org.openoffline.translator.android.packages

import org.openoffline.translator.inference.FluidSpeechExperiment

/** Optional normal-build model. Keep the historical package identity to retain verified preview installations. */
internal object FluidExperimentPackage {
    const val ID = FluidSpeechExperiment.id
    const val BACKEND = "fluid-experimental"
    val descriptor=OfflinePackage(
        ID,"Fluid Speech Pro · Preview",PackageCategory.RECOGNITION,BACKEND,
        FluidSpeechExperiment.languages,PackageKind.ARCHIVE,
        listOf(PackagePart(ID,"fluid-experiment.tar.bz2","https://github.com/etcusr/kat-translator/releases/download/models-fluid-speech-pro-accuracy4-v1/fluid-experiment.tar.bz2",726424587L,"a1dab28f73422ceea211f5167a2d53d21761a042aea2e72f2e8e457657c3fb83")),
        FluidSpeechExperiment.files.map { PackageEntry(it.name,it.bytes,it.sha256) },
        archiveRoot=ID, license="CC BY 4.0 · Fluid Speech Pro by FluidVoice · based on NVIDIA Parakeet TDT v3 · Kat modified activation precision",
        sourceURL=FluidSpeechExperiment.sourceUrl
    )
}
