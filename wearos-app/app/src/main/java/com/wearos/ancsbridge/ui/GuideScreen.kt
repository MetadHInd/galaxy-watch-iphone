package com.wearos.ancsbridge.ui

import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.say
import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.*
import androidx.compose.material.icons.rounded.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.rotary.onRotaryScrollEvent
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import androidx.wear.compose.foundation.AmbientMode
import androidx.wear.compose.foundation.rememberAmbientModeManager
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import com.wearos.ancsbridge.tools.MapLook
import com.wearos.ancsbridge.tools.WatchGuide
import com.wearos.ancsbridge.tools.WatchGuide.Turn
import com.wearos.ancsbridge.tools.WatchTools
import kotlinx.coroutines.delay
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.sin

internal fun imageOf(turn: Turn): ImageVector = when (turn) {
    Turn.STRAIGHT -> Icons.Rounded.Straight
    Turn.SLIGHT_LEFT -> Icons.Rounded.TurnSlightLeft
    Turn.LEFT -> Icons.Rounded.TurnLeft
    Turn.SHARP_LEFT -> Icons.Rounded.TurnSharpLeft
    Turn.U_TURN -> Icons.Rounded.UTurnLeft
    Turn.SLIGHT_RIGHT -> Icons.Rounded.TurnSlightRight
    Turn.RIGHT -> Icons.Rounded.TurnRight
    Turn.SHARP_RIGHT -> Icons.Rounded.TurnSharpRight
    Turn.ARRIVE -> Icons.Rounded.Flag
}

private const val GLIDE_MS = 950

/**
 * How many times to draw the map until the next moment: each step moves it two pixels, too little to see it jump.
 * Drawing at the full pace of the screen used up the battery in little more than an hour. Standing still draws nothing.
 */
internal fun glideSteps(pixels: Float, degrees: Float): Int {
    // A turn moves the edge of the screen about four pixels for each degree
    val far = maxOf(pixels, abs(degrees) * 4)
    return if (far < 0.5f) 0 else ceil(far / 2).toInt().coerceIn(1, 12)
}

/** Degrees to turn the short way round. */
internal fun shortestTurn(from: Float, to: Float): Float = ((to - from) % 360 + 540) % 360 - 180

/**
 * Metres east and north between two moments: against the same square of map or, when the square changed, along the path.
 * Null when it cannot be told, or is a jump.
 */
internal fun movement(before: WatchGuide?, now: WatchGuide): Offset? {
    if (before == null) return null
    val (a, b) = before.tile to now.tile
    if (a != null && b != null && a.key == b.key) return Offset((a.east - b.east).toFloat(), (a.north - b.north).toFloat()).takeIf { it.getDistance() < 100 }
    val metres = before.left - now.left
    if (metres !in 0..100) return null
    return before.stretch(0.0, metres.toDouble()).lastOrNull()?.let { Offset(it.first.toFloat(), it.second.toFloat()) }
}

/** Where the person will be when the next moment comes. The glide goes there, or the arrow would always be a second late. */
internal fun nextPlace(guide: WatchGuide): Offset {
    val start = guide.ahead.getOrNull(1)
    if (guide.speed < 2 || guide.arrived || start == null || hypot(start.first.toFloat(), start.second.toFloat()) > 25f) return Offset.Zero
    return guide.stretch(0.0, guide.speed * GLIDE_MS / 1000.0).lastOrNull()?.let { Offset(it.first.toFloat(), it.second.toFloat()) } ?: Offset.Zero
}

/** Metres shown to each side in the usual view: enough to see the turn, never the whole city. */
internal fun viewRadius(fast: Boolean): Float = if (fast) 210f else 105f

/** Height of the person on the screen: free between the turn above and the time below. */
private const val ME = 0.64f

/** The next turn, how far, and the path ahead with the way forward up. */
@Composable
fun GuideScreen(close: () -> Unit) {
    val guide = WatchTools.guide
    val view = LocalView.current
    val dim = rememberAmbientModeManager().currentAmbientMode is AmbientMode.Ambient
    val state by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val looking = !dim && state.isAtLeast(Lifecycle.State.RESUMED)
    // The screen stays on only around a turn. On the long stretches it may rest: the turn wakes it.
    val stay = guide?.near == true && !guide.arrived
    DisposableEffect(stay) {
        view.keepScreenOn = stay
        onDispose { view.keepScreenOn = false }
    }
    val prefs = remember { view.context.getSharedPreferences("guide", Context.MODE_PRIVATE) }
    var look by remember { mutableStateOf(MapLook(satellite = prefs.getBoolean("satellite", false))) }
    val seen = guide?.let(look::byItself) ?: look
    DisposableEffect(looking, WatchTools.helloId) { onDispose { if (looking) WatchTools.guideInView(false) } }
    // Once the finger rests: each change is a message
    LaunchedEffect(looking, WatchTools.helloId, seen.level, look.satellite, look.east, look.north) {
        if (looking) { delay(120); WatchTools.guideInView(true, seen) }
    }
    LaunchedEffect(look) { if (look.moved) { delay(20_000); look = look.centred() } }
    LaunchedEffect(guide == null) { if (guide == null) close() }
    if (guide == null) return
    // Each moment restarts the wait: silence means the iPhone is out of reach
    var quiet by remember { mutableStateOf(false) }
    LaunchedEffect(guide) { quiet = false; delay(45_000); quiet = true }

    var hint by remember { mutableStateOf(true) }
    LaunchedEffect(Unit) { delay(7_000); hint = false }
    val line = when {
        quiet && !guide.arrived -> say(R.string.route_waiting)
        guide.rerouting -> say(R.string.route_rerouting)
        hint && !guide.near -> say(R.string.route_button_hint)
        else -> guide.street
    }
    ScreenScaffold(timeText = {}) {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            if (!dim) Way(guide, seen, look.changed) { if (it.satellite != look.satellite) prefs.edit().putBoolean("satellite", it.satellite).apply(); look = it }
            Column(Modifier.align(if (dim) Alignment.Center else Alignment.TopCenter).fillMaxWidth()
                .background(if (dim) Color.Black else Color(0xFF0B6B45), RoundedCornerShape(bottomStart = 28.dp, bottomEnd = 28.dp))
                .padding(top = 7.dp, bottom = 5.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(imageOf(guide.turn), contentDescription = guide.turn.name.lowercase().replace('_', ' '), tint = Color.White, modifier = Modifier.size(34.dp))
                    if (!guide.arrived) Text(guide.distance(guide.toTurn), fontSize = 24.sp, fontWeight = FontWeight.Bold, color = Color.White, modifier = Modifier.padding(start = 3.dp))
                }
                Text(line, fontSize = 13.sp, lineHeight = 15.sp, color = Color.White, textAlign = TextAlign.Center, maxLines = if (dim) 2 else 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(horizontal = 26.dp))
            }
            if (dim) return@Box
            Row(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Color(0xF2101418), RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp))
                .padding(top = 3.dp, bottom = 7.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                if (!guide.arrived) Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(guide.time(), fontSize = 16.sp, lineHeight = 18.sp, fontWeight = FontWeight.Bold, color = Color(0xFF86EFAC))
                    Text(guide.distance(guide.left), fontSize = 12.sp, lineHeight = 14.sp, color = Color.White)
                }
                Box(Modifier.padding(start = if (guide.arrived) 0.dp else 10.dp).height(36.dp).clip(CircleShape).background(Color(0xFFB42318))
                    .clickable(onClickLabel = say(R.string.route_end_do), role = Role.Button) { WatchTools.endGuide(); close() }.padding(horizontal = 12.dp),
                    contentAlignment = Alignment.Center) {
                    Text(if (guide.arrived) say(R.string.route_done) else say(R.string.route_end), fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                }
            }
        }
    }
}

/** The most common colour of a map: past its edge, the land goes on. */
private fun landColor(map: ImageBitmap): Color {
    val row = IntArray(map.width)
    val seen = HashMap<Int, Int>()
    for (y in 0 until map.height step 40) {
        map.readPixels(row, startY = y, height = 1)
        for (x in row.indices step 20) seen.merge(row[x], 1, Int::plus)
    }
    return seen.maxByOrNull { it.value }?.let { Color(it.key) } ?: LAND
}

private val LAND = Color(0xFF1B2430)

/** The map. One finger moves it; two fingers, the bezel or the buttons bring it nearer. */
@Composable
private fun BoxScope.Way(guide: WatchGuide, look: MapLook, chosen: Boolean, change: (MapLook) -> Unit) {
    val named = guide.tile
    val streets = named?.let(WatchTools::tile)
    // Asked again when it got lost on the way; then the next one
    LaunchedEffect(named?.key, streets == null) {
        while (true) { named?.let(WatchTools::wantTile); delay(4_000) }
    }
    // The last square stays until the new one is here
    var held by remember { mutableStateOf<Pair<WatchGuide.Tile, ImageBitmap>?>(null) }
    val shown = if (named != null && streets != null) named to streets else held
    // Between two moments the map glides under the arrow, instead of jumping
    var turned by remember { mutableFloatStateOf(guide.heading.toFloat()) }
    var behind by remember { mutableStateOf(Offset.Zero) }
    val last = remember { arrayOfNulls<WatchGuide>(1) }
    val radius = remember { viewRadius(guide.fast) }
    val width = LocalView.current.width
    LaunchedEffect(guide) {
        val moved = movement(last[0], guide)
        last[0] = guide
        // A square without its successor yet moves along with the way
        held = if (named != null && streets != null) shown
            else held?.let { (tile, image) -> moved?.let { tile.copy(east = tile.east - it.x.roundToInt(), north = tile.north - it.y.roundToInt()) to image } }
        val from = if (moved == null) Offset.Zero else behind + moved
        behind = from
        val way = -nextPlace(guide) - from
        val before = turned
        val spin = shortestTurn(before, guide.heading.toFloat())
        val steps = glideSteps(way.getDistance() * width * 0.42f / radius * look.zoom, spin)
        for (step in 1..steps) {
            behind = from + way * (step.toFloat() / steps)
            turned = before + spin * step / steps
            delay(GLIDE_MS.toLong() / steps)
        }
    }
    val zoom by animateFloatAsState(look.zoom, tween(180), label = "zoom")
    val land = remember(shown?.second) { shown?.second?.let(::landColor) ?: LAND }
    val now by rememberUpdatedState(look)
    val touched by rememberUpdatedState(chosen)
    val set by rememberUpdatedState(change)
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    // The lower button of the watch is Back: hands in gloves can press it. A swipe from the left edge still leaves the route
    BackHandler { set((if (touched) now else MapLook(satellite = now.satellite)).nextView()) }
    fun DrawScope.at(east: Float, north: Float, scale: Float, angle: Double): Offset {
        val (c, s) = cos(angle).toFloat() to sin(angle).toFloat()
        val (x, y) = east - look.east to north - look.north
        // Turned so that the way forward points up
        return Offset(size.width / 2 + (x * c - y * s) * scale, size.height * ME - (x * s + y * c) * scale)
    }
    Canvas(Modifier.fillMaxSize().background(land)
        .onRotaryScrollEvent { set(now.zoomed(exp(it.verticalScrollPixels / 400f))); true }
        .focusRequester(focus).focusable()) {
        val scale = size.width * 0.42f / radius * zoom
        val angle = Math.toRadians(turned.toDouble())
        val (east, north) = behind
        fun spot(x: Float, y: Float) = at(x + east, y + north, scale, angle)
        shown?.let { (tile, image) ->
            val side = tile.span * scale
            val middle = spot(tile.east.toFloat(), tile.north.toFloat())
            rotate(tile.heading - turned, middle) {
                drawImage(image, dstOffset = IntOffset((middle.x - side / 2).toInt(), (middle.y - side / 2).toInt()), dstSize = IntSize(side.toInt(), side.toInt()), filterQuality = FilterQuality.Medium)
            }
        }
        val me = at(0f, 0f, scale, angle)
        val way = guide.ahead.map { spot(it.first.toFloat(), it.second.toFloat()) }
        val start = way.getOrNull(1)
        // Not on the route yet: dots lead to it
        if (start != null && (start - me).getDistance() > 16.dp.toPx()) {
            val dots = PathEffect.dashPathEffect(floatArrayOf(1f, 9.dp.toPx()))
            drawLine(Color.White, me, start, 7.dp.toPx(), StrokeCap.Round, dots)
            drawLine(Color(0xFF1A73E8), me, start, 5.dp.toPx(), StrokeCap.Round, dots)
        }
        fun line(points: List<Offset>) = Path().apply { points.forEachIndexed { index, at -> if (index == 0) moveTo(at.x, at.y) else lineTo(at.x, at.y) } }
        val route = line(way.drop(1))
        val near = if (look.zoom >= 0.78f) 1f else 0.7f
        for ((color, width) in listOf(Color.White to 15.dp, Color(0xFF0B47A1) to 12.5.dp, Color(0xFF2E8BFF) to 9.dp))
            drawPath(route, color, style = Stroke(width.toPx() * near, cap = StrokeCap.Round, join = StrokeJoin.Round))
        // An arrow over the route shows the turn itself
        val half = 15.dp.toPx() / scale
        val bend = if (guide.arrived || look.zoom < 0.78f) emptyList() else guide.stretch(guide.toTurn - half.toDouble(), guide.toTurn + half * 1.2).map { spot(it.first.toFloat(), it.second.toFloat()) }
        if (bend.size > 1) {
            drawPath(line(bend), Color.White, style = Stroke(4.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
            val tip = bend.last()
            val from = bend[bend.size - 2]
            val way1 = (tip - from).let { it / it.getDistance().coerceAtLeast(0.01f) }
            val side = Offset(-way1.y, way1.x) * 6.dp.toPx()
            drawPath(line(listOf(tip + way1 * 9.dp.toPx(), tip + side, tip - side)).apply { close() }, Color.White)
        }
        // The person: an arrow, always the way forward
        val r = 13.dp.toPx()
        drawCircle(Color(0x55000000), r * 1.15f, me)
        drawCircle(Color.White, r, me)
        drawPath(line(listOf(Offset(me.x, me.y - r * 0.72f), Offset(me.x + r * 0.55f, me.y + r * 0.55f), Offset(me.x, me.y + r * 0.25f), Offset(me.x - r * 0.55f, me.y + r * 0.55f))).apply { close() }, Color(0xFF2563EB))
    }
    // The left edge stays free: a swipe from there still goes back
    Box(Modifier.fillMaxSize().padding(start = 18.dp).pointerInput(Unit) {
        detectTransformGestures { _, drag, pinch, _ ->
            val scale = (size.width + 18.dp.toPx()) * 0.42f / radius * now.zoom
            set((if (pinch != 1f) now.zoomed(pinch) else now).dragged(drag.x, drag.y, scale, turned))
        }
    })
    MapButton(Icons.Rounded.Remove, "farther", Modifier.align(Alignment.CenterStart).padding(start = 3.dp)) { set(now.zoomed(1 / 1.7f)) }
    MapButton(Icons.Rounded.Add, "nearer", Modifier.align(Alignment.CenterEnd).padding(end = 3.dp)) { set(now.zoomed(1.7f)) }
    Row(Modifier.align(Alignment.BottomCenter).padding(bottom = 50.dp).fillMaxWidth().padding(horizontal = 20.dp), horizontalArrangement = Arrangement.SpaceBetween) {
        MapButton(if (look.satellite) Icons.Rounded.Map else Icons.Rounded.SatelliteAlt, if (look.satellite) say(R.string.route_map_do) else say(R.string.route_satellite_do)) {
            set((if (touched) now else now.centred()).copy(satellite = !now.satellite))
        }
        if (chosen) MapButton(Icons.Rounded.MyLocation, say(R.string.route_me_do), tint = Color(0xFF8AB4F8)) { set(now.centred()) }
    }
}

@Composable
private fun MapButton(image: ImageVector, does: String, modifier: Modifier = Modifier, tint: Color = Color.White, act: () -> Unit) {
    Box(modifier.size(38.dp).clip(CircleShape).clickable(onClickLabel = does, role = Role.Button, onClick = act), contentAlignment = Alignment.Center) {
        Box(Modifier.size(31.dp).background(Color(0xCC101418), CircleShape), contentAlignment = Alignment.Center) {
            Icon(image, contentDescription = does, tint = tint, modifier = Modifier.size(19.dp))
        }
    }
}
