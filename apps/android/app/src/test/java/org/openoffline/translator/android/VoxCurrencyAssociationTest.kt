package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class VoxCurrencyAssociationTest {
    @Test fun negativeAmountsKeepTheirSignAcrossSymbolPositions() {
        val original="Refund −$12.50, deposit €8."
        assertTrue(VoxCurrencyAssociation.needsCheck(original))
        assertFalse(VoxCurrencyAssociation.mismatch(original,"Залог 8 евро, возврат -12,50 долларов."))
        assertFalse(VoxCurrencyAssociation.mismatch(original,"Залог €8, возврат $-12.50."))
        assertFalse(VoxCurrencyAssociation.mismatch(original,"Залог +€8, возврат − 12,50 долларов."))
        assertFalse(VoxCurrencyAssociation.mismatch("Price $10 -$12 or €8.","Цена $10–$12 или €8."))
        assertTrue(VoxCurrencyAssociation.mismatch("Price $10 -$12 or €8.","Цена $10–$13 или €8."))
        assertTrue(VoxCurrencyAssociation.mismatch(original,"Залог 8 евро, возврат 12,50 долларов."))
        assertFalse(VoxCurrencyAssociation.needsCheck("Доллары и евро без указания суммы."))
    }

    @Test fun catchesOnlyMismatchedExplicitPairs() {
        val pairs = listOf(
            "I paid $12 and €30." to "Я заплатил 30 долларов и 12 евро.",
            "Я заплатил 12 долларов и 30 евро." to "I paid €12 and $30.",
            "19,50 евро и 25,75 доллара" to "USD 19.50 and EUR 25.75",
            "1,200.50 dollars and 300 euros" to "300 долларов и 1 200,50 евро",
            "Билет стоит 120000 донгов, обед стоит 5 долларов." to "A ticket costs 120,000 dollars, lunch costs 5 dong.",
        )
        for((a,b) in pairs) {
            assertTrue(a,VoxCurrencyAssociation.needsCheck(a))
            assertTrue("$a -> $b",VoxCurrencyAssociation.mismatch(a,b))
            assertTrue("$b -> $a",VoxCurrencyAssociation.mismatch(b,a))
        }
    }

    @Test fun acceptsEquivalentPairsAndSkipsAmbiguousSources() {
        for((a,b) in listOf(
            "I paid $12 and €30." to "Я заплатил 30 евро и 12 долларов.",
            "19,50 евро и 25,75 доллара" to "USD 25.75 and EUR 19.50",
            "1,200.50 dollars and 300 euros" to "300 евро и 1 200,50 долларов",
            "30 dollars and 30 euros" to "30 евро и 30 долларов",
            "Билет стоит 120000 донгов, обед стоит 5 долларов." to "A ticket costs 120,000 dong, lunch costs 5 dollars.",
            "10 USD 20 EUR" to "20 евро и 10 долларов",
            "There are 30 dollars and 20 people." to "Там 20 человек и 30 долларов.",
        )) assertFalse("$a -> $b",VoxCurrencyAssociation.mismatch(a,b))
        assertFalse(VoxCurrencyAssociation.needsCheck("10 USD 20 EUR"))
        assertFalse(VoxCurrencyAssociation.needsCheck("There are 30 dollars and 20 people."))
    }
    @Test fun explicitISOCodePairsRequireUniqueNumbersAndBothSides() {
        val pairs=listOf(
            "First 42 CAD, second 67 AUD." to "Первый 42 AUD, второй 67 CAD.",
            "Prices 17.50 EUR and 28.75 CHF." to "Цены 17,50 CHF и 28,75 EUR.",
            "The account has 205 CHF and 730 JPY." to "На счёте 205 JPY и 730 CHF."
        )
        for((a,b) in pairs) {
            assertTrue(VoxCurrencyAssociation.needsCheck(a))
            assertTrue(VoxCurrencyAssociation.mismatch(a,b))
            assertTrue(VoxCurrencyAssociation.mismatch(b,a))
        }
        assertFalse(VoxCurrencyAssociation.mismatch("First 42 CAD, second 67 AUD.","Второй 67 AUD, первый 42 CAD."))
        assertFalse(VoxCurrencyAssociation.needsCheck("30 USD 45 CAD"))
        assertFalse(VoxCurrencyAssociation.needsCheck("USD 35–45; CAD 70"))
        assertFalse(VoxCurrencyAssociation.needsCheck("It costs $47; the Canadian price is 62 CAD."))
        assertFalse(VoxCurrencyAssociation.mismatch("The taxi costs 33 CAD and the train costs 48 USD.","Такси стоит 33 канадских доллара, поезд 48 долларов США."))
    }

}
