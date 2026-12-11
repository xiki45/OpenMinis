package com.openminis.app.agent

import com.openminis.app.data.model.LLMModel
import com.openminis.app.data.model.ModelEntry
import com.openminis.app.data.model.ModelOverrides
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * [T-system-prompt-inject] Pure-function coverage for [PromptInjectStore]
 * assembly helpers and the [LLMModel.userPromptFragment] field contract.
 * File I/O is exercised via the Settings page; there is no JVM Context
 * harness in this repo.
 */
class PromptInjectStoreTest {

    // -- withInjectSegment --------------------------------------------------

    @Test fun `no inject segment is byte-identical`() {
        assertEquals("IDPROSE", PromptInjectStore.withInjectSegment("ID", null, "PROSE"))
        assertEquals("IDPROSE", PromptInjectStore.withInjectSegment("ID", "", "PROSE"))
        assertEquals("IDPROSE", PromptInjectStore.withInjectSegment("ID", "  \n ", "PROSE"))
    }

    @Test fun `inject segment sits between identity and prose`() {
        assertEquals(
            "ID\n\nINJECT\n\nPROSE",
            PromptInjectStore.withInjectSegment("ID", "INJECT", "PROSE"),
        )
        // Surrounding whitespace in the segment is normalised away.
        assertEquals(
            "ID\n\nINJECT\n\nPROSE",
            PromptInjectStore.withInjectSegment("ID", "\nINJECT\n", "PROSE"),
        )
    }

    // -- swapUserFragment ---------------------------------------------------

    @Test fun `swap replaces the previous fragment at the tail`() {
        val prompt = "BASE\n\nOLD_FRAGMENT"
        assertEquals(
            "BASE\n\nNEW_FRAGMENT",
            PromptInjectStore.swapUserFragment(prompt, "OLD_FRAGMENT", "NEW_FRAGMENT"),
        )
    }

    @Test fun `swap appends when there was no previous fragment`() {
        assertEquals(
            "BASE\n\nNEW_FRAGMENT",
            PromptInjectStore.swapUserFragment("BASE", null, "NEW_FRAGMENT"),
        )
    }

    @Test fun `swap strips when the new model has no fragment`() {
        assertEquals(
            "BASE",
            PromptInjectStore.swapUserFragment("BASE\n\nOLD_FRAGMENT", "OLD_FRAGMENT", null),
        )
        assertEquals(
            "BASE",
            PromptInjectStore.swapUserFragment("BASE\n\nOLD_FRAGMENT", "OLD_FRAGMENT", "  "),
        )
    }

    @Test fun `swap is a no-op when neither side has a fragment`() {
        assertEquals("BASE", PromptInjectStore.swapUserFragment("BASE", null, null))
        assertEquals("BASE", PromptInjectStore.swapUserFragment("BASE", "", ""))
    }

    @Test fun `swap leaves a prompt without the recorded suffix untouched apart from appending`() {
        // Previous fragment not at the tail (e.g. prompt rebuilt elsewhere):
        // strip is skipped, the new fragment still lands at the end.
        assertEquals(
            "BASE OLD\n\nNEW_FRAGMENT",
            PromptInjectStore.swapUserFragment("BASE OLD", "OLD_FRAGMENT", "NEW_FRAGMENT"),
        )
    }

    @Test fun `swap keeps null prompt null`() {
        assertNull(PromptInjectStore.swapUserFragment(null, "A", "B"))
    }

    // -- preset ids ---------------------------------------------------------

    @Test fun `preset id validation`() {
        assertTrue(PromptInjectStore.isValidPresetId("redteam"))
        assertTrue(PromptInjectStore.isValidPresetId("a"))
        assertTrue(PromptInjectStore.isValidPresetId("Model_X-1"))
        assertFalse(PromptInjectStore.isValidPresetId(""))
        assertFalse(PromptInjectStore.isValidPresetId("-leading-dash"))
        assertFalse(PromptInjectStore.isValidPresetId("has space"))
        assertFalse(PromptInjectStore.isValidPresetId("a/b"))
        assertFalse(PromptInjectStore.isValidPresetId("a".repeat(65)))
        assertTrue(PromptInjectStore.isValidPresetId("a".repeat(64)))
    }

    @Test fun `preset id normalisation`() {
        assertEquals("my-preset", PromptInjectStore.normalizePresetId("  My Preset "))
        assertEquals("a-b", PromptInjectStore.normalizePresetId("a/b"))
        assertEquals("redteam", PromptInjectStore.normalizePresetId("RedTeam"))
    }

    // -- LLMModel.userPromptFragment ---------------------------------------

    @Test fun `user fragment defaults to null and survives copy`() {
        val model = LLMModel(id = "m1", displayName = "M1", provider = "p")
        assertNull(model.userPromptFragment)
        assertNull(PromptInjectStore.userFragmentOf(model))
        val withFragment = model.copy(userPromptFragment = "  be terse  ")
        assertEquals("be terse", PromptInjectStore.userFragmentOf(withFragment))
        // models.dev enrichment goes through copy() with named fields only.
        val enriched = withFragment.copy(contextWindow = 128_000)
        assertEquals("be terse", PromptInjectStore.userFragmentOf(enriched))
    }

    @Test fun `user fragment tolerates configs written before the field existed`() {
        val legacy = """{"id":"m1","displayName":"M1","provider":"p"}"""
        val decoded = Json.decodeFromString<LLMModel>(legacy)
        assertNull(decoded.userPromptFragment)
        val current = """{"id":"m1","displayName":"M1","provider":"p","userPromptFragment":"hi"}"""
        assertEquals("hi", Json.decodeFromString<LLMModel>(current).userPromptFragment)
    }

    @Test fun `model entry projects userPromptFragment from ModelOverrides`() {
        val base = LLMModel(id = "m1", displayName = "M1", provider = "p")
        val overrides = ModelOverrides(userPromptFragment = "be concise")
        assertFalse(overrides.isEmpty)
        val entry = ModelEntry(providerInstanceId = "inst", baseModel = base, overrides = overrides)
        assertTrue(entry.isUserModified)
        assertEquals("be concise", PromptInjectStore.userFragmentOf(entry.model))
        // Resetting overrides clears the effective fragment.
        val reset = entry.copy(overrides = ModelOverrides())
        assertNull(PromptInjectStore.userFragmentOf(reset.model))
    }
}
