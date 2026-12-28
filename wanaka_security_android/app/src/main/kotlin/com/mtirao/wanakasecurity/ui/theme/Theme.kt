package com.mtirao.wanakasecurity.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle

// Wanaka Cross-Platform Design Tokens
val BrandEmerald = Color(0xFF059669)
val BrandEmeraldDark = Color(0xFF10B981)
val BrandSky = Color(0xFF0EA5E9)
val StatusRed = Color(0xFFE11D48)
val StatusOrange = Color(0xFFF97316)
val StatusIndigo = Color(0xFF4F46E5)
val SlateHeroTop = Color(0xFF334155)
val SlateHeroBottom = Color(0xFF1E293B)

val BrandGradient = Brush.linearGradient(
    colors = listOf(BrandEmeraldDark, BrandSky)
)

val ArmedGradient = Brush.linearGradient(
    colors = listOf(BrandEmerald, Color(0xFF0284C7))
)

val CriticalGradient = Brush.linearGradient(
    colors = listOf(StatusRed, Color(0xFFEA580C))
)

val DisarmedGradient = Brush.linearGradient(
    colors = listOf(SlateHeroTop, SlateHeroBottom)
)

private val LightColors = lightColorScheme(
    primary = BrandEmerald,
    onPrimary = Color.White,
    secondary = BrandSky,
    onSecondary = Color.White,
    background = Color(0xFFF8FAFC),
    onBackground = Color(0xFF0F172A),
    surface = Color.White,
    onSurface = Color(0xFF0F172A),
    surfaceVariant = Color(0xFFF1F5F9),
    onSurfaceVariant = Color(0xFF475569),
    outlineVariant = Color(0xFFCBD5E1),
    error = StatusRed,
    onError = Color.White
)

private val DarkColors = darkColorScheme(
    primary = BrandEmeraldDark,
    onPrimary = Color(0xFF022C22),
    secondary = BrandSky,
    onSecondary = Color(0xFF082F49),
    background = Color(0xFF020617),
    onBackground = Color(0xFFF8FAFC),
    surface = Color(0xFF0F172A),
    onSurface = Color(0xFFF8FAFC),
    surfaceVariant = Color(0xFF1E293B),
    onSurfaceVariant = Color(0xFF94A3B8),
    outlineVariant = Color(0xFF334155),
    error = Color(0xFFFB7185),
    onError = Color(0xFF4C0519)
)

fun TextStyle.tabular(): TextStyle = copy(fontFeatureSettings = "tnum")

@Composable
fun WanakaSecurityTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit
) {
    val colorScheme = if (darkTheme) DarkColors else LightColors
    MaterialTheme(
        colorScheme = colorScheme,
        typography = Typography(),
        content = content
    )
}
