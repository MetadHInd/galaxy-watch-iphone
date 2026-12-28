package com.wearos.ancsbridge.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import org.junit.Assert.assertTrue
import org.junit.Test

class KitTest {
    private fun contrast(a: Color, b: Color): Float {
        val (dark, light) = listOf(a.luminance(), b.luminance()).sorted()
        return (light + 0.05f) / (dark + 0.05f)
    }

    @Test fun `text and icons read on black and on a card`() {
        for (ink in listOf(Color.White, Ink.Quiet, Ink.Blue, Ink.Green, Ink.Red, Ink.Orange)) for (back in listOf(Color.Black, Ink.Card))
            assertTrue("$ink on $back", contrast(ink, back) >= 4.5f)
    }

    @Test fun `white reads on every button`() {
        for (fill in listOf(Ink.Key, Ink.FillBlue, Ink.FillGreen, Ink.FillRed)) assertTrue("$fill", contrast(Color.White, fill) >= 4.5f)
    }
}
