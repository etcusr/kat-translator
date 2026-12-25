package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test
import org.openoffline.translator.android.packages.PackageMessages

class UiStringsTest {
    @Test fun selectedLanguageAndSystemFallback() {
        assertEquals("es", UiStrings.language("es", listOf("ru-RU")))
        assertEquals("tr", UiStrings.language("system", listOf("tr-TR", "en-US")))
        assertEquals("es", UiStrings.language("system", listOf("fr-FR", "es_ES")))
        assertEquals("en", UiStrings.language("system", listOf("sr-Latn-ME")))
        assertEquals("ru", UiStrings.language("invalid", listOf("ru-RU")))
        assertEquals("en", UiStrings.language(null, emptyList()))
    }
    @Test fun settingsAndMessagesUseSelectedDictionary() {
        assertEquals("Ajustes", UiStrings.text("Настройки", language="es"))
        assertEquals("Ayarlar", UiStrings.text("Настройки", language="tr"))
        assertEquals("Descargado y verificado", UiStrings.text("Скачано и проверено", language="es"))
        assertEquals("Konuşma tanıma paketi indirilemedi. İndirmeye devam edebilirsiniz.", UiStrings.text("Не удалось скачать пакет распознавания. Можно продолжить загрузку.", language="tr"))
    }
    @Test fun fluidInstalledHeadingDoesNotConflictWithDeviceRecommendation() {
        val installed=org.openoffline.translator.android.packages.PackagePhase.INSTALLED
        val missing=org.openoffline.translator.android.packages.PackagePhase.ABSENT
        val expected=mapOf("en" to "Fluid Speech Pro · installed","ru" to "Fluid Speech Pro · установлена",
            "es" to "Fluid Speech Pro · instalado","tr" to "Fluid Speech Pro · yüklü")
        for((lang,title) in expected) {
            assertEquals(title,fluidRecommendationTitle(installed,true,lang))
            assertEquals(title,fluidRecommendationTitle(installed,false,lang))
            assertNotEquals(title,fluidRecommendationTitle(missing,true,lang))
            assertNotEquals(fluidRecommendationTitle(missing,true,lang),fluidRecommendationTitle(missing,false,lang))
        }
        assertEquals("Recommended: Fluid Speech Pro",fluidRecommendationTitle(missing,true,"en"))
        assertEquals("Рекомендуется: Fluid Speech Pro",fluidRecommendationTitle(missing,true,"ru"))
        assertEquals("Recomendado: Fluid Speech Pro",fluidRecommendationTitle(missing,true,"es"))
        assertEquals("Önerilen: Fluid Speech Pro",fluidRecommendationTitle(missing,true,"tr"))
    }
    @Test fun interpolationPreservesUserDataAndPercentSigns() {
        assertEquals("Caracteres: 17", UiStrings.text("Символов: %@", null, "es", 17))
        assertEquals("%@ 100% indirilemedi. Yeniden denemek için dokunun.", UiStrings.text("Не удалось скачать %@. Нажмите, чтобы повторить.", null, "tr", "%@ 100%"))
        assertEquals("Seslendirme indiriliyor: test · 50%", UiStrings.text("unknown", "Seslendirme indiriliyor: %@ · %@%", "tr", "test", 50))
    }
    @Test fun downloadErrorsAndLanguageNamesAreLocalized() {
        assertEquals("El servidor ha devuelto HTTP 403", PackageMessages.display("Сервер вернул HTTP 403", "es"))
        assertEquals("Boş alan yetersiz. 120 MB daha gerekiyor", PackageMessages.display("Недостаточно свободного места. Нужно ещё 120 МБ", "tr"))
        assertEquals("español", UiStrings.languageName("es", "Испанский", "Spanish", "es"))
        assertEquals("Türkçe", UiStrings.languageName("tr", "Турецкий", "Turkish", "tr"))
        assertEquals("native error 42", PackageMessages.display("native error 42", "tr"))
    }
}
