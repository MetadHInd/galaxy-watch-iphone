package com.wearos.ancsbridge.ui

import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.util.LruCache
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.random.Random

/** Two colors that run into each other while wet. White reads on both and on anything between. */
internal data class Pigment(val main: Color, val second: Color) {
    companion object {
        /** The lightest a paint may be under white text: 4.5 to 1. */
        const val LIGHTEST = 0.18f

        fun of(color: Color): Pigment {
            val top = max(color.red, max(color.green, color.blue))
            val low = min(color.red, min(color.green, color.blue))
            val span = top - low
            if (span < 0.08f) return Pigment(color, readable(lerp(color, Color(0xFF6D28D9), 0.55f)))
            val hue = 60 * when (top) {
                color.red -> ((color.green - color.blue) / span + 6) % 6
                color.green -> (color.blue - color.red) / span + 2
                else -> (color.red - color.green) / span + 4
            }
            return Pigment(color, readable(Color.hsv((hue + 42) % 360, min(1f, span / top), min(1f, top * 1.05f))))
        }

        fun readable(color: Color): Color {
            var paint = color
            while (paint.luminance() > LIGHTEST) paint = lerp(paint, Color.Black, 0.06f)
            return paint
        }
    }
}

/** What is hinted at in the paint, thin and pale, behind the icon. */
internal enum class Motif { NONE, RAYS, STAFF, CONTOURS, BLADES, RIPPLES, LEAVES, DAYS, BUBBLES, STARS, SUN }

/** What the weather looks like. */
internal enum class Scene { SUN, NIGHT, CLOUDS, FOG, RAIN, SNOW, STORM;
    companion object {
        fun of(code: Int, day: Boolean): Scene = when (code) {
            0, 1 -> if (day) SUN else NIGHT
            45, 48 -> FOG
            in 51..67, in 80..82 -> RAIN
            in 71..77, 85, 86 -> SNOW
            in 95..99 -> STORM
            else -> CLOUDS
        }
    }
}

/** The sky in the middle of the home screen. All dark enough for its text. */
internal fun skyPaint(hour: Int): Pair<Pigment, Motif> = when (hour) {
    in 5..7 -> Pigment(Color(0xFF5A2444), Color(0xFF6B3413)) to Motif.SUN
    in 8..16 -> Pigment(Color(0xFF0C3A63), Color(0xFF0F4A4C)) to Motif.SUN
    in 17..19 -> Pigment(Color(0xFF452058), Color(0xFF6E2A1C)) to Motif.SUN
    else -> Pigment(Color(0xFF131A44), Color(0xFF2B1A52)) to Motif.STARS
}

/** The wet edge of a stain: the shape of a button that a hand painted. Pure. */
internal object Edge {
    /** How far it wanders from the clean shape, as a part of the short side. */
    const val WANDER = 0.045f

    /** Points around a box with round corners, each moved in or out by a few slow waves. x, y, x, y… */
    fun around(random: Random, left: Float, top: Float, width: Float, height: Float, corner: Float, wander: Float): FloatArray {
        val r = min(corner, min(width, height) / 2)
        val flatW = width - 2 * r
        val flatH = height - 2 * r
        val arc = (PI / 2 * r).toFloat()
        val whole = 2 * flatW + 2 * flatH + 4 * arc
        val count = (whole / max(4f, min(width, height) / 14)).roundToInt().coerceIn(40, 220)
        val waves = List(5) { Triple(2 + it * 2 + random.nextInt(2), random.nextFloat() * 2 * PI.toFloat(), wander * (0.5f - it * 0.07f)) }
        val total = waves.sumOf { it.third.toDouble() }.toFloat()
        val points = FloatArray(count * 2)
        for (i in 0 until count) {
            val t = i.toFloat() / count
            val push = waves.sumOf { (n, start, tall) -> (tall * sin(2 * PI * n * t + start)) }.toFloat() * (wander / total)
            var along = t * whole
            var x = 0f; var y = 0f; var nx = 0f; var ny = 0f
            fun turn(cx: Float, cy: Float, from: Double) {
                val angle = from + along / r
                nx = cos(angle).toFloat(); ny = sin(angle).toFloat(); x = cx + r * nx; y = cy + r * ny
            }
            when {
                along < flatW -> { x = left + r + along; y = top; ny = -1f }
                along < flatW + arc -> { along -= flatW; turn(left + width - r, top + r, -PI / 2) }
                along < flatW + arc + flatH -> { along -= flatW + arc; x = left + width; y = top + r + along; nx = 1f }
                along < flatW + 2 * arc + flatH -> { along -= flatW + arc + flatH; turn(left + width - r, top + height - r, 0.0) }
                along < 2 * flatW + 2 * arc + flatH -> { along -= flatW + 2 * arc + flatH; x = left + width - r - along; y = top + height; ny = 1f }
                along < 2 * flatW + 3 * arc + flatH -> { along -= 2 * flatW + 2 * arc + flatH; turn(left + r, top + height - r, PI / 2) }
                along < 2 * flatW + 3 * arc + 2 * flatH -> { along -= 2 * flatW + 3 * arc + flatH; x = left; y = top + height - r - along; nx = -1f }
                else -> { along -= 2 * flatW + 3 * arc + 2 * flatH; turn(left + r, top + r, PI) }
            }
            points[2 * i] = x + nx * push
            points[2 * i + 1] = y + ny * push
        }
        return points
    }
}

/**
 * Watercolor. Each picture is painted once and kept: after that it costs what any image does,
 * and nothing here moves or wakes the watch.
 */
internal object Studio {
    private val kept = object : LruCache<String, ImageBitmap>(6 * 1024 * 1024) {
        override fun sizeOf(key: String, value: ImageBitmap) = value.width * value.height * 4
    }

    private fun once(key: String, paint: () -> Bitmap): ImageBitmap =
        kept.get(key) ?: paint().asImageBitmap().also { it.prepareToDraw(); kept.put(key, it) }

    private fun brush(color: Color, alpha: Float, line: Float = 0f) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        this.color = color.copy(alpha = alpha).toArgb()
        if (line > 0) { style = Paint.Style.STROKE; strokeWidth = line; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND }
    }

    private fun path(points: FloatArray) = Path().apply {
        val n = points.size / 2
        fun x(i: Int) = points[2 * (i % n)]
        fun y(i: Int) = points[2 * (i % n) + 1]
        moveTo((x(0) + x(1)) / 2, (y(0) + y(1)) / 2)
        for (i in 1..n) quadTo(x(i), y(i), (x(i) + x(i + 1)) / 2, (y(i) + y(i + 1)) / 2)
        close()
    }

    /** [spill] is the paper around the shape, where drops fall. [quiet] is for cards: less of everything. */
    fun stain(width: Int, height: Int, spill: Float, corner: Float, seed: Int, pigment: Pigment, motif: Motif, quiet: Boolean): ImageBitmap =
        once("$width $height $spill $corner $seed $pigment $motif $quiet") {
            val random = Random(seed)
            val picture = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(picture)
            val w = width - 2 * spill
            val h = height - 2 * spill
            val s = min(w, h)
            val cx = width / 2f
            val cy = height / 2f
            val wander = min(if (quiet) 3f else s * Edge.WANDER, max(spill * 0.8f, 1.5f))
            fun edge(inset: Float) = path(Edge.around(random, spill + inset, spill + inset, w - 2 * inset, h - 2 * inset, max(2f, corner - inset), wander))
            val light = lerp(pigment.main, Color.White, 0.5f)
            val glow = lerp(pigment.second, Color.White, 0.5f)

            // Water running into the paper
            val body = edge(s * 0.015f)
            if (!quiet) canvas.drawPath(body, brush(pigment.main, 0.55f).apply { maskFilter = BlurMaskFilter(s * 0.05f, BlurMaskFilter.Blur.NORMAL) })
            // Washes that almost match, and the body that carries the text
            repeat(if (quiet) 1 else 3) { canvas.drawPath(edge(0f), brush(if (it == 1) pigment.second else pigment.main, 0.42f)) }
            canvas.drawPath(body, brush(pigment.main, 1f))

            canvas.save(); canvas.clipPath(body)
            // The second color, dropped in while the first was wet
            val from = random.nextDouble(2 * PI)
            val sx = cx + (w * 0.42f * cos(from)).toFloat()
            val sy = cy + (h * 0.42f * sin(from)).toFloat()
            canvas.drawPaint(Paint().apply {
                shader = RadialGradient(sx, sy, max(w, h) * 0.72f, intArrayOf(pigment.second.toArgb(), pigment.second.copy(alpha = 0.75f).toArgb(), pigment.second.copy(alpha = 0f).toArgb()),
                    floatArrayOf(0f, 0.4f, 1f), Shader.TileMode.CLAMP)
            })
            // It dries darker below
            canvas.drawPaint(Paint().apply { shader = LinearGradient(0f, spill, 0f, height - spill, 0x00000000, if (quiet) 0x22000000 else 0x40000000, Shader.TileMode.CLAMP) })
            // Where a drop of water pushed the pigment away
            repeat(if (quiet) 1 else 3) {
                val size = s * (0.22f + random.nextFloat() * 0.3f)
                val bloom = path(Edge.around(random, random.nextFloat() * (width - size), random.nextFloat() * (height - size), size, size, size / 2, size * 0.09f))
                canvas.drawPath(bloom, brush(Color.Black, 0.10f))
                canvas.drawPath(bloom, brush(light, if (quiet) 0.07f else 0.16f, max(1f, s * 0.009f)))
            }
            draw(motif, canvas, random, cx, cy, s, light)
            // Grain of the paper
            val dark = brush(Color.Black, 0.16f)
            val pale = brush(Color.White, 0.06f)
            repeat((w * h / 26).toInt().coerceAtMost(2600)) {
                canvas.drawCircle(random.nextFloat() * width, random.nextFloat() * height, 0.5f + random.nextFloat() * 0.8f, if (it % 3 == 0) pale else dark)
            }
            canvas.restore()

            // Pigment gathers at the edge where the water dries
            canvas.drawPath(body, brush(light, if (quiet) 0.20f else 0.55f, max(1f, s * 0.012f)))
            if (!quiet) {
                canvas.drawPath(edge(s * 0.03f), brush(glow, 0.30f, max(1f, s * 0.007f)))
                canvas.drawPath(edge(0f), brush(light, 0.26f, max(1f, s * 0.018f)))
                if (spill >= 4) repeat(7) {
                    val angle = random.nextDouble(2 * PI)
                    val far = 0.5f + spill / s * (0.45f + random.nextFloat() * 0.4f)
                    val drop = s * (0.006f + random.nextFloat() * 0.018f)
                    val x = cx + ((w - s) / 2 * cos(angle) + s * far * cos(angle)).toFloat()
                    val y = cy + (s * far * sin(angle)).toFloat()
                    canvas.drawCircle(x, y, drop, brush(if (it % 2 == 0) light else glow, 0.6f))
                }
            }
            picture
        }

    private fun draw(motif: Motif, canvas: Canvas, random: Random, cx: Float, cy: Float, s: Float, light: Color) {
        val thin = brush(light, 0.34f, max(1f, s * 0.014f))
        val soft = brush(light, 0.17f)
        fun ring(r: Float, paint: Paint = thin) = canvas.drawPath(path(Edge.around(random, cx - r, cy - r, 2 * r, 2 * r, r, r * 0.03f)), paint)
        fun leaf(x: Float, y: Float, angle: Double, long: Float) {
            val ex = x + (long * cos(angle)).toFloat(); val ey = y + (long * sin(angle)).toFloat()
            val px = (-sin(angle) * long * 0.32).toFloat(); val py = (cos(angle) * long * 0.32).toFloat()
            val shape = Path().apply { moveTo(x, y); quadTo((x + ex) / 2 + px, (y + ey) / 2 + py, ex, ey); quadTo((x + ex) / 2 - px, (y + ey) / 2 - py, x, y) }
            canvas.drawPath(shape, soft); canvas.drawPath(shape, thin); canvas.drawLine(x, y, ex, ey, thin)
        }
        when (motif) {
            Motif.NONE -> Unit
            Motif.RAYS -> repeat(16) {
                val a = it * PI / 8; val from = s * 0.34f; val to = s * if (it % 2 == 0) 0.47f else 0.42f
                canvas.drawLine(cx + (from * cos(a)).toFloat(), cy + (from * sin(a)).toFloat(), cx + (to * cos(a)).toFloat(), cy + (to * sin(a)).toFloat(), thin)
            }
            Motif.RIPPLES -> for (r in listOf(0.24f, 0.33f, 0.42f)) ring(s * r)
            Motif.CONTOURS -> for (r in listOf(0.13f, 0.21f, 0.29f, 0.38f, 0.48f)) {
                val size = 2 * r * s
                canvas.drawPath(path(Edge.around(random, cx - s * 0.12f - size / 2, cy + s * 0.08f - size / 2, size, size, size / 2, size * 0.08f)), thin)
            }
            Motif.STAFF -> repeat(5) { line ->
                val y = cy + (line - 2) * s * 0.085f
                canvas.drawPath(Path().apply {
                    moveTo(cx - s / 2, y + s * 0.06f)
                    cubicTo(cx - s * 0.2f, y - s * 0.12f, cx + s * 0.15f, y + s * 0.14f, cx + s / 2, y - s * 0.05f)
                }, thin)
            }
            Motif.BLADES -> {
                ring(s * 0.43f)
                repeat(6) {
                    val a = it * PI / 3; val b = a + PI * 0.62
                    canvas.drawLine(cx + (s * 0.43f * cos(a)).toFloat(), cy + (s * 0.43f * sin(a)).toFloat(),
                        cx + (s * 0.30f * cos(b)).toFloat(), cy + (s * 0.30f * sin(b)).toFloat(), thin)
                }
            }
            Motif.LEAVES -> {
                for (side in listOf(-1, 1)) repeat(4) {
                    val a = PI / 2 + side * (0.55 + it * 0.42)
                    val x = cx + (s * 0.41f * cos(a)).toFloat(); val y = cy + (s * 0.41f * sin(a)).toFloat()
                    leaf(x, y, a + side * 1.15, s * 0.15f)
                }
            }
            Motif.DAYS -> for (row in -2..2) for (day in -2..2) {
                val d = s * 0.055f; val x = cx + day * s * 0.18f; val y = cy + row * s * 0.18f
                canvas.drawRoundRect(RectF(x - d, y - d, x + d, y + d), d * 0.4f, d * 0.4f, if ((row + day) % 3 == 0) soft else thin)
            }
            Motif.BUBBLES -> repeat(9) {
                val a = it * 2 * PI / 9 + random.nextDouble(0.3); val r = s * (0.035f + random.nextFloat() * 0.06f)
                val x = cx + (s * 0.39f * cos(a)).toFloat(); val y = cy + (s * 0.39f * sin(a)).toFloat()
                canvas.drawCircle(x, y, r, soft); canvas.drawCircle(x, y, r, thin)
            }
            Motif.STARS -> {
                repeat(34) {
                    val a = random.nextDouble(2 * PI); val far = s * (0.30f + random.nextFloat() * 0.17f)
                    canvas.drawCircle(cx + (far * cos(a)).toFloat(), cy + (far * sin(a)).toFloat(), s * (0.003f + random.nextFloat() * 0.006f), brush(Color.White, 0.35f + random.nextFloat() * 0.5f))
                }
                // A thin moon, up on the right and away from the text
                val r = s * 0.06f; val x = cx + s * 0.27f; val y = cy - s * 0.29f
                val moon = Path().apply { addCircle(x, y, r, Path.Direction.CW) }
                moon.op(Path().apply { addCircle(x - r * 0.55f, y - r * 0.3f, r, Path.Direction.CW) }, Path.Op.DIFFERENCE)
                canvas.drawPath(moon, brush(Color(0xFFFFF1C9), 0.9f))
            }
            Motif.SUN -> {
                val x = cx + s * 0.27f; val y = cy - s * 0.30f
                canvas.drawCircle(x, y, s * 0.10f, brush(Color(0xFFFFC46B), 0.35f).apply { maskFilter = BlurMaskFilter(s * 0.05f, BlurMaskFilter.Blur.NORMAL) })
                canvas.drawCircle(x, y, s * 0.045f, brush(Color(0xFFFFE0A3), 0.9f))
                // Hills far below the text
                repeat(3) {
                    val y0 = cy + s * (0.30f + it * 0.06f)
                    canvas.drawPath(Path().apply {
                        moveTo(cx - s / 2, y0); cubicTo(cx - s * 0.25f, y0 - s * 0.09f, cx - s * 0.05f, y0 + s * 0.07f, cx + s * 0.15f, y0 - s * 0.02f)
                        quadTo(cx + s * 0.32f, y0 - s * 0.08f, cx + s / 2, y0); lineTo(cx + s / 2, cy + s / 2); lineTo(cx - s / 2, cy + s / 2); close()
                    }, brush(Color.Black, 0.20f))
                }
            }
        }
    }

    /** A painted sky that ends in black: there the screen spends nothing. The text goes over it, so all of it is faint. */
    fun sky(width: Int, height: Int, color: Color, scene: Scene): ImageBitmap = once("sky $width $height $color $scene") {
        val random = Random(scene.ordinal + 20)
        val picture = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(picture)
        val w = width.toFloat()
        val h = height.toFloat()
        val other = lerp(Pigment.of(color).second, Color.Black, 0.35f)
        fun soft(size: Float) = BlurMaskFilter(size, BlurMaskFilter.Blur.NORMAL)
        canvas.drawPaint(brush(color, 0.75f))
        repeat(7) {
            val wide = w * (0.45f + random.nextFloat() * 0.5f); val tall = h * (0.25f + random.nextFloat() * 0.3f)
            val wash = path(Edge.around(random, random.nextFloat() * w - wide / 2, random.nextFloat() * h * 0.7f - tall / 3, wide, tall, tall / 2, tall * 0.12f))
            canvas.drawPath(wash, brush(if (it % 2 == 0) other else color, 0.5f).apply { maskFilter = soft(w * 0.03f) })
            canvas.drawPath(wash, brush(lerp(color, Color.White, 0.35f), 0.12f, 1.5f))
        }
        fun cloud(x: Float, y: Float, s: Float, strength: Float) {
            val shape = Path()
            for ((dx, dy, r) in listOf(Triple(-0.5f, 0.1f, 0.3f), Triple(-0.12f, -0.12f, 0.42f), Triple(0.35f, 0f, 0.34f), Triple(0.62f, 0.16f, 0.22f)))
                shape.op(path(Edge.around(random, x + (dx - r) * s, y + (dy - r) * s, 2 * r * s, 2 * r * s, r * s, r * s * 0.07f)), Path.Op.UNION)
            canvas.drawPath(shape, brush(Color.White, strength * 0.5f).apply { maskFilter = soft(s * 0.08f) })
            canvas.drawPath(shape, brush(Color.White, strength * 0.4f))
            canvas.drawPath(shape, brush(Color.White, strength * 1.3f, 1.5f))
        }
        when (scene) {
            Scene.SUN -> {
                val x = w * 0.80f; val y = h * 0.24f
                canvas.drawCircle(x, y, w * 0.17f, brush(Color(0xFFFFB84D), 0.35f).apply { maskFilter = soft(w * 0.06f) })
                canvas.drawPath(path(Edge.around(random, x - w * 0.075f, y - w * 0.075f, w * 0.15f, w * 0.15f, w * 0.075f, 2f)), brush(Color(0xFFFFD27A), 0.55f))
                repeat(14) {
                    val a = it * PI / 7; val from = w * 0.105f; val to = w * (0.135f + random.nextFloat() * 0.04f)
                    canvas.drawLine(x + (from * cos(a)).toFloat(), y + (from * sin(a)).toFloat(), x + (to * cos(a)).toFloat(), y + (to * sin(a)).toFloat(), brush(Color(0xFFFFD27A), 0.5f, w * 0.007f))
                }
            }
            Scene.NIGHT -> {
                repeat(60) { canvas.drawCircle(random.nextFloat() * w, random.nextFloat() * h * 0.8f, 0.6f + random.nextFloat() * 1.4f, brush(Color.White, 0.2f + random.nextFloat() * 0.5f)) }
                val r = w * 0.07f; val x = w * 0.80f; val y = h * 0.26f
                val moon = Path().apply { addCircle(x, y, r, Path.Direction.CW) }
                moon.op(Path().apply { addCircle(x - r * 0.5f, y - r * 0.3f, r * 0.95f, Path.Direction.CW) }, Path.Op.DIFFERENCE)
                canvas.drawPath(moon, brush(Color(0xFFFFF1C9), 0.75f))
            }
            Scene.CLOUDS -> { cloud(w * 0.20f, h * 0.24f, w * 0.17f, 0.13f); cloud(w * 0.80f, h * 0.36f, w * 0.21f, 0.15f) }
            Scene.FOG -> repeat(7) { line ->
                val y = h * (0.10f + line * 0.1f)
                canvas.drawPath(Path().apply { moveTo(0f, y); cubicTo(w * 0.3f, y - h * 0.05f, w * 0.6f, y + h * 0.06f, w, y - h * 0.02f) }, brush(Color.White, 0.10f, h * 0.035f))
            }
            Scene.RAIN, Scene.STORM, Scene.SNOW -> {
                cloud(w * 0.20f, h * 0.17f, w * 0.18f, 0.13f); cloud(w * 0.78f, h * 0.22f, w * 0.22f, 0.15f)
                repeat(if (scene == Scene.SNOW) 46 else 38) {
                    val x = random.nextFloat() * w; val y = h * (0.28f + random.nextFloat() * 0.6f)
                    if (scene == Scene.SNOW) canvas.drawCircle(x, y, 1f + random.nextFloat() * 2.4f, brush(Color.White, 0.35f))
                    else canvas.drawLine(x, y, x - w * 0.012f, y + h * (0.05f + random.nextFloat() * 0.05f), brush(Color(0xFF9BD4FF), 0.34f, 1.8f))
                }
                if (scene == Scene.STORM) canvas.drawPath(Path().apply {
                    moveTo(w * 0.80f, h * 0.30f); lineTo(w * 0.74f, h * 0.48f); lineTo(w * 0.79f, h * 0.47f); lineTo(w * 0.75f, h * 0.64f)
                    lineTo(w * 0.86f, h * 0.43f); lineTo(w * 0.81f, h * 0.44f); lineTo(w * 0.85f, h * 0.30f); close()
                }, brush(Color(0xFFFDE68A), 0.6f))
            }
        }
        repeat(1800) { canvas.drawCircle(random.nextFloat() * w, random.nextFloat() * h, 0.5f + random.nextFloat() * 0.7f, brush(Color.Black, 0.20f)) }
        canvas.drawPaint(Paint().apply {
            shader = LinearGradient(0f, 0f, 0f, h, intArrayOf(-0x1000000, -0x1000000, 0), floatArrayOf(0f, 0.35f, 1f), Shader.TileMode.CLAMP)
            xfermode = android.graphics.PorterDuffXfermode(android.graphics.PorterDuff.Mode.DST_IN)
        })
        picture
    }

    /** One turn of a wide brush: many hairs, loaded where it lands and dry where it leaves the paper. */
    fun ring(size: Int, thick: Float, color: Color, seed: Int): ImageBitmap = once("ring $size $thick $color $seed") {
        val random = Random(seed)
        val picture = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(picture)
        val c = size / 2f
        val outer = c - thick * 0.3f
        val pale = lerp(color, Color.White, 0.45f)
        val hairs = 15
        repeat(hairs) { hair ->
            val r = outer - thick * hair / hairs
            val start = -128f + random.nextFloat() * 10
            val long = 344f - random.nextFloat() * (if (hair % 3 == 0) 90f else 26f)
            val tone = if (random.nextInt(4) == 0) pale else lerp(color, Color.Black, random.nextFloat() * 0.35f)
            val wobble = random.nextFloat() * 1.6f - 0.8f
            val box = RectF(c - r + wobble, c - r, c + r + wobble, c + r)
            canvas.drawArc(box, start, long, false, brush(tone, 0.72f, thick / hairs * (1.1f + random.nextFloat())))
            // The dry end breaks up
            canvas.drawArc(box, start + long + 3, 5f + random.nextFloat() * 8, false, brush(tone, 0.4f, thick / hairs))
        }
        repeat(5) {
            val a = random.nextDouble(2 * PI); val far = c - thick * 0.25f
            canvas.drawCircle(c + (far * cos(a)).toFloat(), c + (far * sin(a)).toFloat(), 0.8f + random.nextFloat() * thick * 0.16f, brush(pale, 0.7f))
        }
        picture
    }

    /** A short stroke under a title. */
    fun stroke(width: Int, height: Int, color: Color, seed: Int): ImageBitmap = once("stroke $width $height $color $seed") {
        val random = Random(seed)
        val picture = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(picture)
        val hairs = 9
        repeat(hairs) { hair ->
            val y = height * (0.2f + 0.6f * hair / hairs)
            val from = random.nextFloat() * width * 0.07f
            val to = width * (1f - random.nextFloat() * 0.24f)
            val tone = if (hair % 3 == 0) lerp(color, Color.White, 0.4f) else color
            canvas.drawPath(Path().apply { moveTo(from, y + height * 0.12f); cubicTo(width * 0.3f, y - height * 0.2f, width * 0.65f, y + height * 0.2f, to, y - height * 0.05f) },
                brush(tone, 0.75f, height / hairs * 0.95f))
        }
        picture
    }
}

/** Paint behind, a little beyond the edges. What answers to the finger is the whole shape. */
@Composable
internal fun Modifier.painted(pigment: Pigment, seed: Int, motif: Motif = Motif.NONE, corner: Dp? = null, spill: Dp = 0.dp, quiet: Boolean = false): Modifier =
    drawWithCache {
        val out = spill.toPx()
        val picture = Studio.stain((size.width + 2 * out).roundToInt().coerceAtLeast(8), (size.height + 2 * out).roundToInt().coerceAtLeast(8), out,
            corner?.toPx() ?: (size.minDimension / 2), seed, pigment, motif, quiet)
        onDrawBehind { drawImage(picture, Offset(-out, -out)) }
    }

/** A card on which the color of what it is about has been washed. */
@Composable
internal fun Modifier.card(color: Color = Color(0xFF3B5B8C), corner: Dp = 20.dp): Modifier {
    val pigment = remember(color) { cardPigment(color) }
    return painted(pigment, color.hashCode(), corner = corner, quiet = true)
}

/** Dark, so that also gray text reads on it. */
internal fun cardPigment(color: Color): Pigment {
    val paint = Pigment.readable(color)
    return Pigment(lerp(Ink.Card, paint, 0.12f), lerp(Ink.Card, Pigment.of(paint).main, 0.26f))
}
