package com.assimilis.hes

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VaultRulesTest {
    private val s = listOf("4111111111111111", "123", "hunter2!x")

    @Test fun secretsAreHiddenHoweverTheyAreShown() {
        for (t in listOf("4111111111111111", "4111 1111 1111 1111", "Card 4111-1111-1111-1111", "4111 1111 1", "CVV 123", "hunter2!x"))
            assertTrue(t, VaultRules.mask(t, s).startsWith("••••"))
    }

    @Test fun otherWordsStay() {
        for (t in listOf("Total $45.00", "Card number", "12", "Pay now", "")) assertEquals(t, VaultRules.mask(t, s))
    }

    @Test fun lastStepsAreTheOwners() {
        for (t in listOf("Pay $45", "PLACE ORDER", "Continue", "Submit", "", "  ")) assertTrue(t, VaultRules.pays(t))
        for (t in listOf("Card number", "Security code", "Back", "Payer name")) assertFalse(t, VaultRules.pays(t))
    }
}
