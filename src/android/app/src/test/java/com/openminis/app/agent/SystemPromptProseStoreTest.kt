package com.openminis.app.agent

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * [T-system-prompt-prose] Pure-function coverage for [SystemPromptProseStore]:
 * token integrity of the shipped default, splice positions in [assemble]
 * (the byte-identical-with-upstream guarantee), the deleted-token fallbacks,
 * and the CHAR_LIMIT rule. File I/O (load/save/reset) is exercised manually
 * via the Settings page; the store's Android entry points have no JVM
 * harness in this repo.
 */
class SystemPromptProseStoreTest {

    private fun assemble(
        prose: String = SystemPromptProseStore.DEFAULT_CONTENT,
        toolBullets: String = "TOOL_BULLETS_SENTINEL",
        minisUrlNote: String = "MINIS_URL_NOTE_SENTINEL",
        memorySystemSection: String = "MEMORY_SECTION_SENTINEL",
        modelUseDelegateNote: String = " MODEL_DELEGATE_SENTINEL",
        scheduledDelegateNote: String = " SCHEDULED_DELEGATE_SENTINEL",
    ): String = SystemPromptProseStore.assemble(
        prose = prose,
        toolBullets = toolBullets,
        minisUrlNote = minisUrlNote,
        memorySystemSection = memorySystemSection,
        modelUseDelegateNote = modelUseDelegateNote,
        scheduledDelegateNote = scheduledDelegateNote,
    )

    @Test fun `default content carries every dynamic token exactly once`() {
        val tokens = listOf(
            SystemPromptProseStore.TOKEN_TOOL_BULLETS,
            SystemPromptProseStore.TOKEN_MINIS_URL_NOTE,
            SystemPromptProseStore.TOKEN_MODEL_USE_DELEGATE_NOTE,
            SystemPromptProseStore.TOKEN_SCHEDULED_DELEGATE_NOTE,
            SystemPromptProseStore.TOKEN_MEMORY_SYSTEM_SECTION,
        )
        for (token in tokens) {
            assertEquals(
                "token $token must appear exactly once in DEFAULT_CONTENT",
                1,
                SystemPromptProseStore.DEFAULT_CONTENT.split(token).size - 1,
            )
        }
    }

    @Test fun `assemble splices the dynamic segments at their token positions`() {
        val out = assemble()
        // No token survives assembly of the shipped default.
        for (token in listOf(
            SystemPromptProseStore.TOKEN_TOOL_BULLETS,
            SystemPromptProseStore.TOKEN_MINIS_URL_NOTE,
            SystemPromptProseStore.TOKEN_MODEL_USE_DELEGATE_NOTE,
            SystemPromptProseStore.TOKEN_SCHEDULED_DELEGATE_NOTE,
            SystemPromptProseStore.TOKEN_MEMORY_SYSTEM_SECTION,
        )) {
            assertFalse("assembled prompt still contains $token", out.contains(token))
        }
        // Positions match the upstream literal: tools early, minis:// note
        // before the file guidelines, model-use note glued to its bullet,
        // scheduled note glued to its bullet, memory last.
        val toolsAt = out.indexOf("TOOL_BULLETS_SENTINEL")
        val minisAt = out.indexOf("MINIS_URL_NOTE_SENTINEL")
        val modelAt = out.indexOf("MODEL_DELEGATE_SENTINEL")
        val scheduledAt = out.indexOf("SCHEDULED_DELEGATE_SENTINEL")
        val memoryAt = out.indexOf("MEMORY_SECTION_SENTINEL")
        assertTrue(toolsAt >= 0 && toolsAt < minisAt)
        assertTrue(minisAt < modelAt && modelAt < scheduledAt && scheduledAt < memoryAt)
        assertTrue(out.contains("for full usage. MODEL_DELEGATE_SENTINEL"))
        assertTrue(out.contains("for full usage. SCHEDULED_DELEGATE_SENTINEL"))
        // The static anchors around the tokens are the upstream ones.
        assertTrue(out.contains("Available tools:\nTOOL_BULLETS_SENTINEL\n\nShared directory"))
        assertTrue(out.contains("conversation context.MEMORY_SECTION_SENTINEL"))
    }

    @Test fun `assemble prepends tool bullets when the token was edited out`() {
        val prose = SystemPromptProseStore.DEFAULT_CONTENT
            .replace(SystemPromptProseStore.TOKEN_TOOL_BULLETS, "")
        val out = assemble(prose = prose)
        assertTrue(out.startsWith("TOOL_BULLETS_SENTINEL\n\nYou should proactively"))
    }

    @Test fun `assemble re-appends a deleted dynamic segment at the end`() {
        val prose = SystemPromptProseStore.DEFAULT_CONTENT
            .replace(SystemPromptProseStore.TOKEN_MEMORY_SYSTEM_SECTION, "")
        val out = assemble(prose = prose)
        assertTrue(out.endsWith("MEMORY_SECTION_SENTINEL"))
    }

    @Test fun `assemble does not append blank dynamic segments a second time`() {
        val prose = SystemPromptProseStore.DEFAULT_CONTENT
            .replace(SystemPromptProseStore.TOKEN_MODEL_USE_DELEGATE_NOTE, "")
        val out = assemble(prose = prose, modelUseDelegateNote = "")
        assertFalse(out.contains("MODEL_DELEGATE_SENTINEL"))
        assertFalse(out.contains("\n\n\n"))
    }

    @Test fun `isOverLimit follows CHAR_LIMIT`() {
        assertFalse(SystemPromptProseStore.isOverLimit("x".repeat(SystemPromptProseStore.CHAR_LIMIT)))
        assertTrue(SystemPromptProseStore.isOverLimit("x".repeat(SystemPromptProseStore.CHAR_LIMIT + 1)))
        // The shipped default itself must fit.
        assertFalse(SystemPromptProseStore.isOverLimit(SystemPromptProseStore.DEFAULT_CONTENT))
    }
}
