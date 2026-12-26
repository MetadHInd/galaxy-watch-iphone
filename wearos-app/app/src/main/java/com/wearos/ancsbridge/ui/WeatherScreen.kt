package com.wearos.ancsbridge.ui

import android.text.format.DateFormat
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import com.wearos.ancsbridge.tools.AgendaItem
import com.wearos.ancsbridge.tools.Barometer
import com.wearos.ancsbridge.tools.InfoStatus
import com.wearos.ancsbridge.tools.WatchTools
import com.wearos.ancsbridge.tools.WatchWeather
import kotlinx.coroutines.delay
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.TextStyle
import java.util.Date
import java.util.Locale

private val Quiet = Color(0xFFB4B4BB)
private val Rain = Color(0xFF7CC4FF)

/** Icon and color of a WMO weather code. */
internal fun skyOf(code: Int, isDay: Boolean): Pair<ImageVector, Color> = when (code) {
    0, 1 -> if (isDay) Icons.Rounded.WbSunny to Color(0xFFFFC94D) else Icons.Rounded.NightsStay to Color(0xFFC7C9FF)
    45, 48 -> Icons.Rounded.Dehaze to Color(0xFFCBD5E1)
    in 51..67, in 80..82 -> Icons.Rounded.WaterDrop to Rain
    in 71..77, 85, 86 -> Icons.Rounded.AcUnit to Color(0xFFE0F2FE)
    in 95..99 -> Icons.Rounded.Thunderstorm to Color(0xFFFDE68A)
    else -> Icons.Rounded.Cloud to Color(0xFFCBD5E1)
}

/** Altitude in metres while this is on the screen, with the sensor off when the screen is. Null without a barometer or a forecast. */
@Composable
internal fun rememberAltitude(weather: WatchWeather?): Int? {
    val context = LocalContext.current
    var pressure by remember { mutableStateOf<Double?>(null) }
    LifecycleResumeEffect(Unit) {
        val barometer = Barometer(context)
        barometer.start { pressure = it }
        onPauseOrDispose { barometer.stop() }
    }
    val metres = pressure?.let { weather?.altitude(it) }
    LaunchedEffect(metres != null) {
        // Once settled, for the iPhone's screen
        if (metres == null) return@LaunchedEffect
        delay(2_000)
        pressure?.let { weather?.altitude(it) }?.let(WatchTools::sendAltitude)
    }
    return metres
}

@Composable
fun WeatherScreen() {
    val weather = WatchTools.weather
    val altitude = rememberAltitude(weather)
    val state = rememberScalingLazyListState(initialCenterItemIndex = 1)
    LaunchedEffect(Unit) { WatchTools.askWeather() }
    ScreenScaffold(scrollState = state) {
        ScalingLazyColumn(state = state, modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
            if (weather == null) {
                item { Icon(Icons.Rounded.WbSunny, contentDescription = null, tint = Color(0xFFFFC94D), modifier = Modifier.size(30.dp)) }
                item { Hint(when (WatchTools.weatherStatus) {
                    InfoStatus.NOT_SET -> "Open Weather in WearBridge on your iPhone and choose the place."
                    InfoStatus.FAILED -> "The iPhone has no internet now. Try again later."
                    else -> if (WatchTools.helloId == 0L) "Connect to your iPhone to see the weather." else "Asking your iPhone…"
                }) }
                return@ScalingLazyColumn
            }
            item { Text(weather.place, color = Quiet, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis) }
            item {
                val (image, color) = skyOf(weather.code, weather.isDay)
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.semantics(mergeDescendants = true) {}) {
                    Icon(image, contentDescription = null, tint = color, modifier = Modifier.size(48.dp))
                    Text(weather.degrees(weather.celsius), fontSize = 48.sp, lineHeight = 50.sp, fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(start = 8.dp))
                }
            }
            item {
                val today = weather.days.firstOrNull()?.let { "  ↑${weather.degrees(it.high)} ↓${weather.degrees(it.low)}" }.orEmpty()
                Text(WatchWeather.title(weather.code) + today, fontSize = 16.sp, textAlign = TextAlign.Center)
            }
            item { Line(Icons.Rounded.Terrain, Color(0xFFA7D88F), "${altitude ?: weather.elevation} m", if (altitude != null) "Altitude" else "Ground") }
            if (weather.isOld(System.currentTimeMillis())) item { Hint("From ${clock(weather.at)}") }
            item { Heading("Next hours") }
            items(weather.hours.filterIndexed { index, _ -> index % 2 == 0 }) { hour ->
                Forecast("${hour.hour}:00", hour.code, hour.hour in 6..17, hour.rain, weather.degrees(hour.celsius))
            }
            item { Heading("Next days") }
            items(weather.days) { day ->
                Forecast(DayOfWeek.of(day.weekday).getDisplayName(TextStyle.SHORT, Locale.getDefault()), day.code, true, day.rain,
                    "${weather.degrees(day.low)} ${weather.degrees(day.high)}")
            }
        }
    }
}

@Composable
private fun clock(at: Long): String = DateFormat.getTimeFormat(LocalContext.current).format(Date(at))

@Composable
private fun Heading(text: String) = Text(text, color = Quiet, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 8.dp))

@Composable
private fun Hint(text: String) = Text(text, textAlign = TextAlign.Center, fontSize = 15.sp, modifier = Modifier.padding(horizontal = 8.dp))

@Composable
internal fun Line(image: ImageVector, color: Color, value: String, name: String, size: Dp = 26.dp) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 4.dp).semantics(mergeDescendants = true) {}) {
        Icon(image, contentDescription = null, tint = color, modifier = Modifier.size(size))
        Text(value, fontSize = 20.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(horizontal = 8.dp))
        Text(name, color = Quiet, fontSize = 14.sp)
    }
}

@Composable
private fun Forecast(name: String, code: Int, isDay: Boolean, rain: Int, degrees: String) {
    val (image, color) = skyOf(code, isDay)
    Row(Modifier.fillMaxWidth().heightIn(min = 30.dp).padding(horizontal = 10.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically) {
        Text(name, fontSize = 15.sp, maxLines = 1, modifier = Modifier.weight(1f))
        Text("$rain%", color = Rain, fontSize = 13.sp)
        Icon(image, contentDescription = WatchWeather.title(code), tint = color, modifier = Modifier.padding(horizontal = 6.dp).size(20.dp))
        Text(degrees, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End, modifier = Modifier.widthIn(min = 56.dp))
    }
}

/** Days with something, in order. All-day events come first in theirs. Pure. */
internal fun agendaByDay(items: List<AgendaItem>, zone: ZoneId): List<Pair<LocalDate, List<AgendaItem>>> =
    items.groupBy { Instant.ofEpochMilli(it.start).atZone(zone).toLocalDate() }.toSortedMap()
        .map { (day, all) -> day to all.sortedWith(compareBy({ it.kind != AgendaItem.Kind.ALL_DAY }, { it.start })) }

@Composable
fun AgendaScreen() {
    val items = WatchTools.agenda
    val state = rememberScalingLazyListState(initialCenterItemIndex = 1)
    LaunchedEffect(Unit) { WatchTools.askAgenda() }
    val today = LocalDate.now()
    ScreenScaffold(scrollState = state) {
        ScalingLazyColumn(state = state, modifier = Modifier.fillMaxSize().padding(horizontal = 14.dp)) {
            if (items.isNullOrEmpty()) {
                item { Icon(Icons.Rounded.CalendarMonth, contentDescription = null, tint = Color(0xFFFF6B6B), modifier = Modifier.size(30.dp)) }
                item { Hint(when {
                    items != null -> "Nothing in the next 7 days."
                    WatchTools.agendaStatus == InfoStatus.NOT_SET -> "Open Calendar in WearBridge on your iPhone and turn it on."
                    WatchTools.agendaStatus == InfoStatus.NOT_ALLOWED -> "Allow Calendars for WearBridge in your iPhone's settings."
                    WatchTools.helloId == 0L -> "Connect to your iPhone to see your calendar."
                    else -> "Asking your iPhone…"
                }) }
                return@ScalingLazyColumn
            }
            for ((day, all) in agendaByDay(items, ZoneId.systemDefault())) {
                item {
                    Heading(when (day) {
                        today -> "Today"
                        today.plusDays(1) -> "Tomorrow"
                        else -> "${day.dayOfWeek.getDisplayName(TextStyle.FULL, Locale.getDefault())} ${day.dayOfMonth}"
                    })
                }
                items(all) { item ->
                    Row(Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 4.dp).semantics(mergeDescendants = true) {},
                        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(if (item.kind == AgendaItem.Kind.REMINDER) Icons.Rounded.TaskAlt else Icons.Rounded.Event, contentDescription = null,
                            tint = if (item.kind == AgendaItem.Kind.REMINDER) Color(0xFFFFB86B) else Color(0xFFFF6B6B), modifier = Modifier.size(20.dp))
                        Column {
                            Text(item.title, fontSize = 16.sp, lineHeight = 18.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Text(if (item.kind == AgendaItem.Kind.ALL_DAY) "All day" else clock(item.start), color = Quiet, fontSize = 13.sp)
                        }
                    }
                }
            }
        }
    }
}
