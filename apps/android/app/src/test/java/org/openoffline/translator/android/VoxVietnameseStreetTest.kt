package org.openoffline.translator.android

import org.junit.Assert.assertEquals
import org.junit.Test

class VoxVietnameseStreetTest {
    @Test fun preservesExplicitSpellingOnly() {
        val cases = listOf(
            Triple("Идите по адресу: улица Hoàng Diệu, дом 45.", "Hãy đến địa chỉ: 45, đường Hoàng Diowe.", "Hãy đến địa chỉ: 45, đường Hoàng Diệu."),
            Triple("Аптека находится на улице Hoàng Diệu.", "Nhà thuốc này nằm trên đường Hoàng Diowe.", "Nhà thuốc này nằm trên đường Hoàng Diệu."),
            Triple("Идите по адресу: улица Trần Hưng Đạo, дом 29.", "Hãy đến địa chỉ: đường Trần Hưng Dao, số 29.", "Hãy đến địa chỉ: đường Trần Hưng Đạo, số 29."),
            Triple("Аптека на ул. Võ Văn Kiệt.", "Nhà thuốc nằm trên đường Võ Văn Kiet.", "Nhà thuốc nằm trên đường Võ Văn Kiệt."),
            Triple("Идите на улицу Lý Thường Kiệt, дом 37.", "Đường Lý Thường Kiet, số 12.", "Đường Lý Thường Kiệt, số 12."),
            Triple("Идите на улицу Nguyễn Huệ.", "Đi đến đường Nguyễn Huệ.", "Đi đến đường Nguyễn Huệ.")
        )
        for ((original, answer, expected) in cases)
            assertEquals(expected, VoxVietnameseStreet.restore(answer, original, "ru", "vi"))
    }

    @Test fun doesNotGuessOrReplaceAmbiguousNames() {
        val cases = listOf(
            "Аптека на улице Hoang Dieu." to "Nhà thuốc nằm trên đường Hoang Diowe.",
            "Аптека на улице Хоанг Зьеу." to "Nhà thuốc nằm trên đường Hoàng Diowe.",
            "Идите на улицу Hoàng Diệu и улицу Lê Lợi." to "Đường Hoàng Diowe.",
            "Аптека на улице Hoàng Diệu, рядом с Hotel." to "Đường Hoàng Diowe.",
            "Аптека на улице Hoàng Diệu." to "Đường Hoàng Diowe và đường Lê Lợi.",
            "Аптека на улице Hoàng Diệu." to "Đường Nguyễn Huệ.",
            "Аптека на улице Hoàng Diệu." to "Đường Hoàng Văn Diowe.",
            "Аптека на улице Hoàng Diệu." to "Hoàng Diowe.",
            "Аптека на улице Hoàng Diệu." to "Đường Hoàng Lợi.",
            "Аптека на улице Hoàng Diệu." to "Đường Hoàng Diowe ở gần đây.",
            "Слова Hoàng Diệu." to "Đường Hoàng Diowe.",
            "Аптека на улице Hoàng Diệu, а не Lê Lợi." to "Đường Hoàng Diowe."
        )
        for ((original, answer) in cases)
            assertEquals(answer, VoxVietnameseStreet.restore(answer, original, "ru", "vi"))
        val source = "Аптека на улице Hoàng Diệu."
        val answer = "Đường Hoàng Diowe."
        assertEquals(answer, VoxVietnameseStreet.restore(answer, source, "ru", "en"))
        assertEquals(answer, VoxVietnameseStreet.restore(answer, source, "en", "vi"))
        assertEquals(answer, VoxVietnameseStreet.restore(answer, source, "ru", "vi", completeInput = false))
    }
}
