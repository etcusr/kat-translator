package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class TranslationRoutingTest {
    private class Resource(private val name: String, private val events: MutableList<String>) : AutoCloseable {
        override fun close() { events += name }
    }
    @Test fun switchingModelsReleasesThePreviousRuntimeAndLeaseBeforeLoading() {
        val events = mutableListOf<String>()
        val resources = TranslationResources<Resource, Resource>()
        resources.vox = Resource("close vox", events)
        resources.voxLease = Resource("close vox lease", events)
        resources.useIndex()
        assertEquals(listOf("close vox", "close vox lease"), events)
        assertNull(resources.vox); assertNull(resources.voxLease)
        resources.index = Resource("close index", events)
        resources.indexLease = Resource("close index lease", events)
        resources.useVox()
        assertEquals(listOf("close vox", "close vox lease", "close index", "close index lease"), events)
        assertNull(resources.index); assertNull(resources.indexLease)
        resources.close()
        assertEquals(4, events.size)
    }
    @Test fun openingFailureOrCancellationReleasesThePackageForRemoval() {
        val events = mutableListOf<String>()
        val resources = TranslationResources<Resource, Resource>()
        assertThrows(UnsatisfiedLinkError::class.java) {
            resources.openIndex(Resource("failed lease", events), { throw UnsatisfiedLinkError() }, {})
        }
        assertThrows(IllegalStateException::class.java) {
            resources.openIndex(Resource("cancelled lease", events), { Resource("cancelled engine", events) }) {
                error("cancelled during load")
            }
        }
        assertNull(resources.index)
        assertNull(resources.indexLease)
        resources.close()
        assertEquals(listOf("failed lease", "cancelled engine", "cancelled lease"), events)
        val loaded = resources.openIndex(Resource("lease", events), { Resource("engine", events) }, {})
        assertSame(loaded, resources.index)
        resources.close()
        assertEquals(listOf("engine","lease"), events.takeLast(2))
    }

    @Test fun oneDictationReusesItsCompactTranslatorUntilPressureOrClose() {
        val events = mutableListOf<String>()
        val resources = TranslationResources<Resource, Resource>()
        fun use(retain: Boolean) = resources.withVox(retain,
            { events += "acquire"; Resource("release", events) },
            { events += "load"; Resource("unload", events) }, {}) { it }
        val first = use(true)
        repeat(5) { assertSame(first, use(true)) }
        assertEquals(listOf("acquire", "load"), events)
        resources.close()
        assertEquals(listOf("unload", "release"), events.takeLast(2))
        assertNotSame(first, use(false))
        assertNull(resources.vox)
        assertNull(resources.voxLease)
        resources.close()
        assertEquals(2, events.count { it == "release" })
    }

    @Test fun interruptedVoiceTranslationCannotLeaveTheModelOrPackageLocked() {
        for (failAt in listOf("acquire", "load", "cancel", "run")) {
            val events = mutableListOf<String>()
            val resources = TranslationResources<Resource, Resource>()
            assertThrows(IllegalStateException::class.java) {
                resources.withVox(true, {
                    check(failAt != "acquire")
                    Resource("release", events)
                }, {
                    check(failAt != "load")
                    Resource("unload", events)
                }, { check(failAt != "cancel" || resources.vox == null) }) { check(failAt != "run") }
            }
            resources.close()
            assertNull(resources.vox)
            assertNull(resources.voxLease)
            assertEquals(when (failAt) {
                "acquire" -> emptyList()
                "load" -> listOf("release")
                else -> listOf("unload", "release")
            }, events)
        }
    }

    @Test fun sameLanguagePassesThroughWithoutResolvingOrLoadingAnyModel() {
        assertEquals("Hello", TranslationRouting.translate("Hello", "en", "en") { error("Must not load a model") })
        assertEquals("Привет", TranslationRouting.translate("Hello", "en", "ru") { "Привет" })
    }
}
