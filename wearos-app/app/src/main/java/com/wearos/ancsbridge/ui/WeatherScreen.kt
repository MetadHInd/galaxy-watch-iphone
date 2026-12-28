package com.wearos.ancsbridge.ui

import com.wearos.ancsbridge.R
import com.wearos.ancsbridge.Say
import com.wearos.ancsbridge.say
import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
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
import com.wearos.ancsbridge.tools.WeatherDetails
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.TextStyle
import java.util.Date
import java.util.Locale

private val Quiet = Ink.Quiet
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
internal fun rememberAltitude(weather: WatchWeather?): Int? = rememberAir(weather).second

/** Pressure in hPa and altitude in metres. */
@Composable
internal fun rememberAir(weather: WatchWeather?): Pair<Double?, Int?> {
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
        pressure?.let(WatchTools::onPressure)
    }
    return pressure to metres
}

@Composable
fun WeatherScreen() {
    val weather = WatchTools.weather
    val (pressure, altitude) = rememberAir(weather)
    val more = WatchTools.weatherMore?.takeIf { it.at == weather?.at }
    val state = rememberScalingLazyListState(initialCenterItemIndex = 1)
    LaunchedEffect(Unit) { WatchTools.askWeather() }
    // Dim and only at the top: on this screen black pixels are off and spend nothing
    val sky = weather?.let { skyTone(it.code, it.isDay) } ?: Color.Black
    ScreenScaffold(scrollState = state, modifier = Modifier.drawWithCache {
        val picture = weather?.let { Studio.sky(size.width.toInt(), (size.height * 0.62f).toInt(), lerp(Color.Black, sky, 0.75f), Scene.of(it.code, it.isDay)) }
        onDrawBehind { picture?.let { drawImage(it) } }
    }) {
        ScalingLazyColumn(state = state, modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
            if (weather == null) {
                item { Icon(Icons.Rounded.WbSunny, contentDescription = null, tint = Color(0xFFFFC94D), modifier = Modifier.size(30.dp)) }
                item { Hint(when (WatchTools.weatherStatus) {
                    InfoStatus.NOT_SET -> say(R.string.weather_choose)
                    InfoStatus.FAILED -> say(R.string.weather_no_internet)
                    else -> if (WatchTools.helloId == 0L) say(R.string.weather_connect) else say(R.string.asking_iphone)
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
                val today = weather.days.firstOrNull()?.let { "\n↑${weather.degrees(it.high)}  ↓${weather.degrees(it.low)}" }.orEmpty()
                Text(Say.shown(WatchWeather.title(weather.code)) + today, lineHeight = 20.sp, fontSize = 16.sp, textAlign = TextAlign.Center)
            }
            more?.feels?.let { feels ->
                item { Text(say(R.string.weather_feels, weather.degrees(feels)) + more.humidity?.let { " · $it%" }.orEmpty(), fontSize = 15.sp, textAlign = TextAlign.Center) }
            }
            item { Line(Icons.Rounded.Terrain, Color(0xFFA7D88F), "${altitude ?: weather.elevation} m", if (altitude != null) say(R.string.altitude) else say(R.string.weather_ground)) }
            if (weather.isOld(System.currentTimeMillis())) item { Hint(say(R.string.weather_from, clock(weather.at))) }
            item { Heading(say(R.string.weather_hours)) }
            items(weather.hours.filterIndexed { index, _ -> index % 2 == 0 }) { hour ->
                Forecast("${hour.hour}:00", hour.code, hour.hour in 6..17, hour.rain, weather.degrees(hour.celsius))
            }
            item { Heading(say(R.string.weather_days)) }
            items(weather.days) { day ->
                Forecast(DayOfWeek.of(day.weekday).getDisplayName(TextStyle.SHORT, Locale.getDefault()), day.code, true, day.rain,
                    "${weather.degrees(day.low)} ${weather.degrees(day.high)}")
            }
            item { Heading(say(R.string.weather_now)) }
            items(figures(weather, more, pressure, WatchTools.pressureChange)) { FigureCard(it.name, it.value, it.note, it.image, it.color) }
        }
    }
}

/** One figure of the forecast. */
internal data class SkyFigure(val image: ImageVector, val color: Color, val name: String, val value: String, val note: String?)

/** Only what is known. [pressure] is the watch's own. */
internal fun figures(weather: WatchWeather, more: WeatherDetails?, pressure: Double?, change: Double?): List<SkyFigure> = buildList {
    fun add(image: ImageVector, color: Color, name: String, value: String?, note: String?) { if (value != null) add(SkyFigure(image, color, name, value, note)) }
    val time = { minutes: Int -> "%d:%02d".format(minutes / 60, minutes % 60) }
    if (more != null) {
        add(Icons.Rounded.WaterDrop, Rain, say(R.string.weather_humidity), more.humidity?.let { "$it%" }, more.dew?.let { say(R.string.weather_dew, weather.degrees(it)) })
        add(Icons.Rounded.Air, Color(0xFFB9E3E8), say(R.string.weather_wind), more.wind?.let(more::speed),
            listOfNotNull(more.windFrom?.let { say(R.string.weather_wind_from, Say.shown(WeatherDetails.wind(it))) }, more.gusts?.let { say(R.string.weather_gusts, more.speed(it)) }).joinToString(", ").ifEmpty { null })
        add(Icons.Rounded.Umbrella, Rain, say(R.string.weather_rain), more.rainPast?.let(more::rain), more.rainNext?.let { say(R.string.weather_rain_next, more.rain(it)) })
        add(Icons.Rounded.WbSunny, Color(0xFFFFC94D), say(R.string.weather_uv), more.uv?.let { "${it.roundToInt()} · ${Say.shown(WeatherDetails.uv(it))}" }, more.uvMax?.let { say(R.string.weather_uv_max, it.roundToInt()) })
        add(Icons.Rounded.Masks, Color(0xFFA7D88F), say(R.string.weather_air), more.air?.toString(), more.air?.let { Say.shown(WeatherDetails.air(it)) })
        add(Icons.Rounded.Visibility, Color(0xFFCBD5E1), say(R.string.weather_visibility), more.visibility?.let(more::distance), null)
    }
    add(Icons.Rounded.Speed, Color(0xFFD9C2FF), say(R.string.weather_pressure), (pressure ?: more?.seaLevel)?.let { "${it.roundToInt()} hPa" },
        if (pressure != null) say(R.string.weather_pressure_wrist) + change?.let { ", ${Say.shown(WeatherDetails.trend(it)).lowercase()}" }.orEmpty() else say(R.string.weather_pressure_sea))
    if (more != null) {
        add(Icons.Rounded.WbTwilight, Color(0xFFFFB07A), say(R.string.weather_sun), more.sunrise?.let { up -> more.sunset?.let { "${time(up)} – ${time(it)}" } }, null)
        add(Icons.Rounded.NightsStay, Color(0xFFC7C9FF), say(R.string.weather_moon), Say.shown(more.moonTitle), say(R.string.weather_moon_lit, more.moonLight))
    }
}

/** The color of the sky at the top of the screen. */
private fun skyTone(code: Int, isDay: Boolean): Color = when (code) {
    0, 1, 2 -> if (isDay) Color(0xFF1D5CA6) else Color(0xFF1B2150)
    45, 48 -> Color(0xFF50585F)
    in 51..67, in 80..82 -> Color(0xFF2C3B4F)
    in 71..77, 85, 86 -> Color(0xFF4C6585)
    in 95..99 -> Color(0xFF34325A)
    else -> if (isDay) Color(0xFF4A5B70) else Color(0xFF1F2838)
}

@Composable
private fun clock(at: Long): String = DateFormat.getTimeFormat(LocalContext.current).format(Date(at))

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
    Row(Modifier.fillMaxWidth().heightIn(min = 40.dp).card(Color(0xFF0369A1), 18.dp).padding(horizontal = 12.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically) {
        Text(name, fontSize = 15.sp, maxLines = 1, softWrap = false, modifier = Modifier.weight(1f))
        Text("$rain%", color = Rain, fontSize = 13.sp)
        Icon(image, contentDescription = Say.shown(WatchWeather.title(code)), tint = color, modifier = Modifier.padding(horizontal = 6.dp).size(20.dp))
        Text(degrees, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End, modifier = Modifier.padding(start = 2.dp))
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
                    items != null -> say(R.string.agenda_nothing)
                    WatchTools.agendaStatus == InfoStatus.NOT_SET -> say(R.string.agenda_turn_on)
                    WatchTools.agendaStatus == InfoStatus.NOT_ALLOWED -> say(R.string.agenda_allow)
                    WatchTools.helloId == 0L -> say(R.string.agenda_connect)
                    else -> say(R.string.asking_iphone)
                }) }
                return@ScalingLazyColumn
            }
            for ((day, all) in agendaByDay(items, ZoneId.systemDefault())) {
                item {
                    Heading(when (day) {
                        today -> say(R.string.today)
                        today.plusDays(1) -> say(R.string.tomorrow)
                        else -> "${day.dayOfWeek.getDisplayName(TextStyle.FULL, Locale.getDefault())} ${day.dayOfMonth}"
                    })
                }
                items(all) { item ->
                    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).card(if (item.kind == AgendaItem.Kind.REMINDER) Color(0xFFB45309) else Color(0xFFB91C1C)).padding(horizontal = 14.dp, vertical = 8.dp).semantics(mergeDescendants = true) {},
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(if (item.kind == AgendaItem.Kind.REMINDER) Icons.Rounded.TaskAlt else Icons.Rounded.Event, contentDescription = null,
                            tint = if (item.kind == AgendaItem.Kind.REMINDER) Color(0xFFFFB86B) else Color(0xFFFF6B6B), modifier = Modifier.size(20.dp))
                        Column {
                            Text(item.title, fontSize = 16.sp, lineHeight = 18.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Text(if (item.kind == AgendaItem.Kind.ALL_DAY) say(R.string.agenda_all_day) else clock(item.start), color = Quiet, fontSize = 13.sp)
                        }
                    }
                }
            }
        }
    }
}
