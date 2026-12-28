package com.wearos.ancsbridge.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.wear.compose.material3.ColorScheme
import androidx.wear.compose.material3.MaterialTheme

/** The same on every watch: black paper and a few paints. Switches and the time picker take their colors from here. */
private val Scheme = ColorScheme(
    primary = Color(0xFF9CC7FF), onPrimary = Color(0xFF06284F), primaryContainer = Color(0xFF14365F), onPrimaryContainer = Color(0xFFD9E8FF),
    primaryDim = Color(0xFF7FB2F2), secondary = Color(0xFFB9C9E8), onSecondary = Color(0xFF14233D),
    tertiary = Color(0xFF9BE0B4), onTertiary = Color(0xFF06351B),
    surfaceContainerLow = Color(0xFF141519), surfaceContainer = Color(0xFF1B1D23), surfaceContainerHigh = Color(0xFF2A2D35),
    onSurface = Color.White, onSurfaceVariant = Color(0xFFB4B6BF), background = Color.Black, onBackground = Color.White
)

@Composable
fun AncsBridgeTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = Scheme, content = content)
}
