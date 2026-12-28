package com.wearos.ancsbridge.ui

import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.say
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Message
import androidx.compose.material.icons.rounded.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import com.wearos.ancsbridge.tools.WatchGuide
import kotlinx.coroutines.delay

/** Center of a circle, as a fraction of the screen, from the middle one. */
internal data class Spot(val x: Float, val y: Float)

/** Eight circles around a large one, like the hours of a clock: everything is in view, nothing to scroll. */
internal object Ring {
    const val RADIUS = 0.372f
    const val SIZE = 0.25f
    const val CENTER = 0.45f

    /** From the top, clockwise. */
    val around = List(8) {
        val angle = Math.PI / 4 * it
        Spot((RADIUS * Math.sin(angle)).toFloat(), (-RADIUS * Math.cos(angle)).toFloat())
    }
}

/** White on each color reads at 4.5:1 or more. */
internal enum class HomeAction(private val labelId: Int, private val purposeId: Int, val image: ImageVector, val color: Color,
                               val needsPhone: Boolean = false, val motif: Motif = Motif.NONE) {
    CALL(R.string.home_call, R.string.home_call_do, Icons.Rounded.Call, Color(0xFF15803D), true, Motif.LEAVES),
    MUSIC(R.string.home_music, R.string.home_music_do, Icons.Rounded.MusicNote, Color(0xFFBE185D), true, Motif.STAFF),
    WEATHER(R.string.home_weather, R.string.home_weather_do, Icons.Rounded.WbSunny, Color(0xFF0369A1), motif = Motif.RAYS),
    CALENDAR(R.string.home_calendar, R.string.home_calendar_do, Icons.Rounded.CalendarMonth, Color(0xFFB91C1C), true, Motif.DAYS),
    MAPS(R.string.home_maps, R.string.home_maps_do, Icons.Rounded.Map, Color(0xFF1D4ED8), motif = Motif.CONTOURS),
    FIND(R.string.home_find, R.string.home_find_do, Icons.Rounded.RingVolume, Color(0xFFB45309), true, Motif.RIPPLES),
    CAMERA(R.string.home_camera, R.string.home_camera_do, Icons.Rounded.CameraAlt, Color(0xFF7C3AED), true, Motif.BLADES),
    ALERTS(R.string.home_alerts, R.string.home_alerts_do, Icons.Rounded.Notifications, Color(0xFF0F766E), motif = Motif.RIPPLES),
    REPLIES(R.string.home_replies, R.string.home_replies_do, Icons.AutoMirrored.Rounded.Message, Color(0xFF0E7490), motif = Motif.BUBBLES),
    MORE(R.string.home_more, R.string.home_more_do, Icons.Rounded.Apps, Color(0xFF52525B), motif = Motif.BUBBLES);

    // Read each time: the watch can change its language
    val label: String get() = say(labelId)
    val purpose: String get() = say(purposeId)
}

/** Eight always: what this watch cannot open gives its place to something useful. */
internal fun homeActions(music: Boolean, maps: Boolean): List<HomeAction> = listOf(
    HomeAction.CALL,
    if (music) HomeAction.MUSIC else HomeAction.ALERTS,
    HomeAction.WEATHER,
    if (maps) HomeAction.MAPS else HomeAction.REPLIES,
    HomeAction.CAMERA, HomeAction.FIND, HomeAction.CALENDAR, HomeAction.MORE
)

/** What the middle circle offers. */
internal enum class Hub { PAIR, CONNECT, WAIT, HEALTH, STEPS, ROUTE }

internal fun hub(online: Boolean, busy: Boolean, paired: Boolean, sensors: Boolean, route: Boolean = false): Hub = when {
    // The way back to a route is never more than one tap away, even if the link is gone for a moment
    route -> Hub.ROUTE
    busy -> Hub.WAIT
    !online -> if (paired) Hub.CONNECT else Hub.PAIR
    !sensors -> Hub.HEALTH
    else -> Hub.STEPS
}

/** What the middle says. */
internal data class HomeNow(val hub: Hub, val steps: Long, val degrees: String?, val route: WatchGuide? = null)

@Composable
internal fun RingHome(actions: List<HomeAction>, now: HomeNow, onHub: () -> Unit, onAction: (HomeAction) -> Unit) {
    // The time is in the middle, so the one at the top gives its place to a button
    ScreenScaffold(timeText = {}) {
        BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            val screen = minOf(maxWidth, maxHeight)
            // The circles open out from the middle, once
            val open = remember { Animatable(0.6f) }
            LaunchedEffect(Unit) {
                open.animateTo(1f, spring(dampingRatio = Spring.DampingRatioLowBouncy, stiffness = Spring.StiffnessMediumLow))
            }
            val online = now.hub == Hub.STEPS || now.hub == Hub.HEALTH || now.hub == Hub.ROUTE
            Center(now, screen * Ring.CENTER, onHub)
            actions.zip(Ring.around).forEach { (action, spot) -> Bubble(action, spot, screen, online, open, onAction) }
        }
    }
}

@Composable
private fun Bubble(action: HomeAction, spot: Spot, screen: Dp, online: Boolean,
                   open: Animatable<Float, *>, onAction: (HomeAction) -> Unit) {
    val size = screen * Ring.SIZE
    Stain(size, Pigment.of(action.color), action.ordinal * 31 + 7, action.motif, action.purpose,
        Modifier
            .offset(x = screen * spot.x, y = screen * spot.y)
            .graphicsLayer {
                translationX = -(1 - open.value) * (screen * spot.x).toPx()
                translationY = -(1 - open.value) * (screen * spot.y).toPx()
            }
            .alpha(if (action.needsPhone && !online) 0.55f else 1f),
        { onAction(action) }) {
        Icon(action.image, contentDescription = null, tint = Color.White, modifier = Modifier.size(size * 0.42f))
        Label(action.label, size * if (action.label.length > 7) 0.165f else 0.19f)
    }
}

/** The time, changed on the minute. */
@Composable
private fun rememberTime(): String {
    val context = LocalContext.current
    val time by produceState(System.currentTimeMillis()) {
        while (true) {
            value = System.currentTimeMillis()
            delay(60_000 - value % 60_000)
        }
    }
    return android.text.format.DateFormat.getTimeFormat(context).format(java.util.Date(time))
        .takeWhile { !it.isWhitespace() } // Android 14 puts a narrow space before "am"
}

@Composable
private fun Center(now: HomeNow, size: Dp, onClick: () -> Unit) {
    if (now.hub == Hub.ROUTE && now.route != null) {
        Stain(size, Pigment.of(Color(0xFF0B6B45)), 3, Motif.CONTOURS, say(R.string.home_route_do), Modifier, onClick, Color.White) {
            Icon(imageOf(now.route.turn), contentDescription = null, tint = Color.White, modifier = Modifier.size(size * 0.32f))
            Label(if (now.route.arrived) say(R.string.home_arrived) else now.route.distance(now.route.toTurn), size * 0.19f, FontWeight.Bold)
            Label(say(R.string.home_route), size * 0.115f)
            Spacer(Modifier.height(size * 0.05f))
        }
        return
    }
    val ring = if (now.hub == Hub.STEPS || now.hub == Hub.HEALTH) Color(0xFF22C55E) else Color(0xFFF59E0B)
    val (purpose, label) = when (now.hub) {
        Hub.PAIR -> say(R.string.home_pair_do) to say(R.string.home_pair)
        Hub.CONNECT -> say(R.string.home_connect_do) to say(R.string.home_connect)
        Hub.WAIT -> say(R.string.home_wait_do) to say(R.string.connecting)
        Hub.HEALTH -> say(R.string.home_health_do) to say(R.string.home_health)
        Hub.STEPS, Hub.ROUTE -> say(R.string.home_day_do) to say(R.string.home_steps, now.steps)
    }
    val (sky, motif) = skyPaint(java.time.LocalTime.now().hour)
    Stain(size, sky, 11, motif, purpose, Modifier, onClick, ring) {
        now.degrees?.let { Label(it, size * 0.13f, color = Color(0xFF9BD4FF)) }
        Label(rememberTime(), size * 0.29f, FontWeight.Bold)
        Label(label, size * when { label.length > 13 -> 0.1f; label.length > 11 -> 0.115f; else -> 0.13f }, color = if (now.hub == Hub.STEPS) Color(0xFF86EFAC) else Color(0xFFFCD34D))
    }
}

/** One stain of paint to touch. [ring] is a turn of the brush around it. */
@Composable
private fun Stain(size: Dp, pigment: Pigment, seed: Int, motif: Motif, purpose: String, modifier: Modifier, onClick: () -> Unit,
                  ring: Color? = null, content: @Composable ColumnScope.() -> Unit) {
    val brushed = if (ring == null) Modifier else Modifier.drawWithCache {
        val side = this.size.minDimension.toInt()
        val picture = Studio.ring(side, side * 0.075f, ring, 4)
        onDrawWithContent { drawImage(picture); drawContent() }
    }
    val paint = if (ring == null) Modifier.painted(pigment, seed, motif, spill = size * 0.085f)
        else Modifier.padding(size * 0.055f).painted(pigment, seed, motif, spill = 2.dp)
    Column(modifier.size(size).tap(purpose, run = onClick).then(brushed).then(paint),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center, content = content)
}

/** Sized from the circle and not from the system font, so a large font never cuts the word. */
@Composable
private fun Label(text: String, height: Dp, weight: FontWeight = FontWeight.Medium, color: Color = Color.White) {
    val size = with(LocalDensity.current) { height.toSp() }
    Text(text, color = color, fontSize = size, lineHeight = size * 1.15f, fontWeight = weight, maxLines = 1, softWrap = false)
}
