package org.openoffline.translator.android

import android.animation.ValueAnimator
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp

private val meterEaseOut = CubicBezierEasing(0f, 0f, .58f, 1f)

@Composable
internal fun Modifier.recordingButtonSemantics(
    label: String,
    paused: Boolean,
    activity: MicrophoneActivity?,
    onPress: () -> Unit,
): Modifier {
    val description = when {
        activity == null -> null
        paused -> tr("Запись на паузе")
        activity.speechDetected -> tr("Слышу речь")
        activity.levels.last() > .08f -> tr("Слышу звук")
        else -> tr("Тихо")
    }
    return semantics {
        contentDescription = label
        if (description != null) stateDescription = description
        role = Role.Button
        onClick { onPress(); true }
    }
}

/** Changing the level must never remeasure the button or replace its pointer handler. */
@Composable
internal fun RecordingButtonFace(
    recording: Boolean,
    paused: Boolean,
    activity: MicrophoneActivity?,
    modifier: Modifier = Modifier,
    reduceMotion: Boolean = !ValueAnimator.areAnimatorsEnabled(),
) {
    Box(modifier, contentAlignment = Alignment.Center) {
        if (recording && activity != null) {
            ActivityBackdrop(activity.levels, paused, reduceMotion)
        }
        Canvas(Modifier.matchParentSize()) {
            val diameter = size.minDimension
            // The waveform passes behind an opaque disc, as in the Apple control.
            drawCircle(Color.Black)
            drawCircle(KatAccent.copy(alpha = .12f))
            drawCircle(KatAccent, radius = diameter / 2 - 8.dp.toPx(), style = Stroke(2.dp.toPx()))
            if (recording) {
                val side = diameter * .32f
                drawRoundRect(KatAccent, center - Offset(side / 2, side / 2),
                    Size(side, side), CornerRadius(side * .10f))
            }
        }
        if (!recording) KatIcon("mic", KatAccent, Modifier.fillMaxSize(.32f))
    }
}

@Composable
private fun ActivityBackdrop(levels: List<Float>, paused: Boolean, reduceMotion: Boolean) {
    if (paused || reduceMotion) {
        Canvas(Modifier.fillMaxSize()) { drawLevels(levels, paused, reduceMotion) }
    } else {
        // Retarget from the currently displayed heights when the next 100 ms sample arrives.
        // One animation drives all 25 bars. Its state is read only during drawing.
        var visible by remember { mutableStateOf(MicrophoneActivity.quiet.levels) }
        LaunchedEffect(levels) {
            val start = visible
            if (start != levels) {
                animate(0f, 1f, animationSpec = tween(140, easing = meterEaseOut)) { fraction, _ ->
                    visible = List(levels.size) { i -> start[i] + (levels[i] - start[i]) * fraction }
                }
            }
        }
        Canvas(Modifier.fillMaxSize()) { drawLevels(visible, paused = false, reduceMotion = false) }
    }
}

/** Matches MicrophoneActivityBarsDisplay. The outer bars fade within the last 12% of each edge. */
private fun DrawScope.drawLevels(levels: List<Float>, paused: Boolean, reduceMotion: Boolean) {
    val diameter = size.minDimension
    val width = diameter * .055f
    val stride = width + diameter * .034f
    val halfSpan = diameter * 1.1f
    val edge = KatAccent.copy(alpha = 0f)
    val tint = Brush.horizontalGradient(0f to edge, .12f to KatAccent, .88f to KatAccent, 1f to edge,
        startX = center.x - halfSpan, endX = center.x + halfSpan)
    val radius = CornerRadius(width / 2)
    for (i in levels.indices) {
        val x = (i - levels.size / 2) * stride
        val level = if (paused) 0f else levels[i].coerceIn(0f, 1f)
        val alpha = if (paused) .07f else .10f + level * .38f
        val height = diameter * if (reduceMotion) .30f else .045f + level * .92f
        drawRoundRect(tint, alpha = alpha,
            topLeft = Offset(center.x + x - width / 2, center.y - height / 2),
            size = Size(width, height), cornerRadius = radius)
    }
}
