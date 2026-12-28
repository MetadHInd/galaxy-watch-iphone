package com.wearos.ancsbridge.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.LocalTextStyle
import androidx.wear.compose.material3.Text

/** The look of every screen but the map: black behind, dark gray cards, color only in icons and accents. */
internal object Ink {
    val Card = Color(0xFF1C1C1E)
    /** A key or a button on black that must stand out from a card. */
    val Key = Color(0xFF2C2C2E)
    /** Second line and headings. */
    val Quiet = Color(0xFFA1A1A8)
    val Blue = Color(0xFF64ABFF)
    val Green = Color(0xFF30D158)
    val Red = Color(0xFFFF6961)
    val Orange = Color(0xFFFF9F0A)
    /** Behind white text. */
    val FillBlue = Color(0xFF0A60D0)
    val FillGreen = Color(0xFF15803D)
    val FillRed = Color(0xFFD70015)
}

/** Shrinks a little while the finger is on it, and only then. */
@Composable
internal fun Modifier.tap(purpose: String? = null, enabled: Boolean = true, run: () -> Unit): Modifier {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.95f else 1f, label = "press")
    return graphicsLayer { scaleX = scale; scaleY = scale }
        .clickable(source, indication = null, enabled = enabled, onClickLabel = purpose, role = Role.Button, onClick = run)
}

@Composable
internal fun Title(text: String, color: Color = Ink.Blue) = Text(text, fontSize = 20.sp, lineHeight = 23.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
    maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 20.dp, vertical = 4.dp).underStroke(color).padding(bottom = 9.dp).semantics { heading() })

/** A stroke of the brush under the words. */
private fun Modifier.underStroke(color: Color) = drawWithCache {
    val picture = Studio.stroke((size.width * 0.86f).toInt().coerceAtLeast(24), 8.dp.toPx().toInt(), color, 5)
    onDrawBehind { drawImage(picture, Offset(size.width * 0.08f, size.height - 8.dp.toPx())) }
}

/** Names the cards under it. */
@Composable
internal fun Heading(text: String) = Text(text, color = Ink.Quiet, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
    modifier = Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = 10.dp, bottom = 2.dp).semantics { heading() })

@Composable
internal fun Hint(text: String) = Text(text, textAlign = TextAlign.Center, fontSize = 15.sp, lineHeight = 19.sp,
    modifier = Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 4.dp))

/** A white icon on its color, as in the settings of a phone. */
@Composable
internal fun Badge(image: ImageVector, color: Color, size: Dp = 32.dp) =
    Box(Modifier.size(size).painted(remember(color) { Pigment.of(color) }, image.name.hashCode(), spill = 2.dp), contentAlignment = Alignment.Center) {
        Icon(image, contentDescription = null, tint = Color.White, modifier = Modifier.size(size * 0.58f))
    }

/** One thing to open: what it is and a line that says what it is for. */
@Composable
internal fun OpenCard(name: String, detail: String?, image: ImageVector, color: Color, run: () -> Unit) {
    Row(Modifier.fillMaxWidth().tap(run = run).heightIn(min = 58.dp).card(color).padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Badge(image, color, 36.dp)
        Column {
            Text(name, fontSize = 17.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold)
            detail?.let { Text(it, color = Ink.Quiet, fontSize = 13.sp, lineHeight = 15.sp, maxLines = 2) }
        }
    }
}

/** One figure, large and in its color. */
@Composable
internal fun FigureCard(name: String, value: String, note: String?, image: ImageVector, color: Color) {
    Row(Modifier.fillMaxWidth().card(color).padding(horizontal = 14.dp, vertical = 8.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(image, contentDescription = null, tint = color, modifier = Modifier.size(26.dp))
        Column {
            Text(name, color = Ink.Quiet, fontSize = 13.sp, lineHeight = 15.sp)
            Text(value, fontSize = 20.sp, lineHeight = 23.sp, fontWeight = FontWeight.SemiBold)
            note?.let { Text(it, fontSize = 13.sp, lineHeight = 15.sp) }
        }
    }
}

/** A wide button. Gray unless it is what one came to do. */
@Composable
internal fun WideButton(text: String, color: Color = Ink.Key, enabled: Boolean = true, run: () -> Unit) {
    Box(Modifier.fillMaxWidth().tap(enabled = enabled, run = run).heightIn(min = 52.dp).ink(color, enabled)
        .padding(horizontal = 16.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
        Text(text, color = if (enabled) Color.White else Ink.Quiet, fontSize = 16.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
    }
}

/** Painted in its color, or washed out while it cannot be used. */
@Composable
private fun Modifier.ink(color: Color, enabled: Boolean): Modifier =
    if (enabled) painted(remember(color) { Pigment.of(color) }, color.hashCode(), spill = 3.dp) else card(Ink.Key, 26.dp)

/** Any button with words or an icon: the paint of [WideButton] with its own content and size. */
@Composable
internal fun PaintButton(onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, color: Color = Ink.Key,
                         motif: Motif = Motif.NONE, content: @Composable RowScope.() -> Unit) {
    val paint = if (motif == Motif.NONE) Modifier.ink(color, enabled) else Modifier.painted(remember(color) { Pigment.of(color) }, color.hashCode(), motif, spill = 5.dp)
    Row(modifier.tap(enabled = enabled, run = onClick).heightIn(min = 48.dp).then(paint).padding(horizontal = 14.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        val style = LocalTextStyle.current.copy(color = if (enabled) Color.White else Ink.Quiet, fontSize = 16.sp, lineHeight = 18.sp,
            fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        CompositionLocalProvider(LocalTextStyle provides style) { content() }
    }
}
