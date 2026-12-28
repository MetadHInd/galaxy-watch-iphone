package com.wearos.ancsbridge.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.hypot
import kotlin.random.Random

class PaintTest {
    private fun contrast(a: Color, b: Color): Float {
        val (dark, light) = listOf(a.luminance(), b.luminance()).sorted()
        return (light + 0.05f) / (dark + 0.05f)
    }

    private fun reads(ink: Color, on: Pigment, what: String) {
        for (step in 0..10) assertTrue("$what at $step", contrast(ink, lerp(on.main, on.second, step / 10f)) >= 4.5f)
    }

    @Test fun `white reads on every button, also where its two colors mix`() {
        for (action in HomeAction.entries) reads(Color.White, Pigment.of(action.color), action.name)
        for (fill in listOf(Ink.Key, Ink.FillBlue, Ink.FillGreen, Ink.FillRed)) reads(Color.White, Pigment.of(fill), "$fill")
    }

    @Test fun `the text of the middle reads at any hour`() {
        for (hour in 0..23) for (ink in listOf(Color.White, Color(0xFF9BD4FF), Color(0xFF86EFAC), Color(0xFFFCD34D))) reads(ink, skyPaint(hour).first, "$hour h")
    }

    @Test fun `gray and colored text read on every card`() {
        for (color in HomeAction.entries.map { it.color } + listOf(Color(0xFF3B5B8C), Color(0xFFFFB86B), Color(0xFF7DD3FC), Color(0xFFFF6B6B), Color(0xFFA7D88F)))
            for (ink in listOf(Color.White, Ink.Quiet, Ink.Blue, Ink.Green, Ink.Red, Ink.Orange)) reads(ink, cardPigment(color), "$ink on $color")
    }

    @Test fun `the edge stays close to the shape one touches`() {
        for (seed in 0..40) {
            val points = Edge.around(Random(seed), 10f, 10f, 100f, 100f, 50f, 4.5f)
            for (i in points.indices step 2) assertTrue(hypot(points[i] - 60, points[i + 1] - 60) in 45.4f..54.6f)
        }
    }

    @Test fun `each weather has its sky`() {
        assertEquals(Scene.SUN, Scene.of(0, true))
        assertEquals(Scene.NIGHT, Scene.of(1, false))
        assertEquals(listOf(Scene.CLOUDS, Scene.FOG, Scene.RAIN, Scene.SNOW, Scene.STORM), listOf(3, 45, 61, 73, 95).map { Scene.of(it, true) })
    }

    @Test fun `a wide button is painted from end to end`() {
        val points = Edge.around(Random(1), 0f, 0f, 300f, 60f, 30f, 2f)
        val xs = points.filterIndexed { i, _ -> i % 2 == 0 }
        val ys = points.filterIndexed { i, _ -> i % 2 == 1 }
        assertTrue(xs.min() < 3 && xs.max() > 297 && ys.min() < 3 && ys.max() > 57)
        assertTrue(xs.min() > -3 && xs.max() < 303 && ys.min() > -3 && ys.max() < 63)
    }
}
