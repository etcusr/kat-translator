package org.openoffline.translator.android

import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlin.math.sin

@Composable
internal fun KatPreparation(checking: Boolean, status: String, progress: Float?, compact: Boolean) {
    var longWait by remember { mutableStateOf(false) }
    // Only the decoration waits. Processing can leave the composition immediately.
    LaunchedEffect(Unit) { delay(1500); longWait = true }
    val fraction = if (checking) null else progress?.takeIf { it.isFinite() }?.coerceIn(0f, 1f)
    val motion = android.animation.ValueAnimator.areAnimatorsEnabled()
    Column(
        Modifier.widthIn(max = 440.dp).testTag("models.preparation"),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Crossfade(
            targetState = longWait && !compact && motion,
            animationSpec = tween(280), label = "preparation.art"
        ) { scene ->
            Box(Modifier.fillMaxWidth().height(if (compact) 92.dp else 144.dp), contentAlignment = Alignment.Center) {
                if (scene) {
                    CatProgress(fraction, Modifier.fillMaxWidth(), prominent = true)
                } else {
                    val markSize = if (compact) 86.dp else 144.dp
                    Canvas(Modifier.size(markSize)) {
                        drawCircle(
                            brush = Brush.radialGradient(listOf(KatAccent.copy(alpha = .10f), Color.Transparent),
                                center = center, radius = markSize.toPx() * .94f),
                            radius = markSize.toPx() * .94f
                        )
                    }
                    Image(painterResource(R.drawable.kat_launch), contentDescription = null,
                        modifier = Modifier.size(markSize).testTag("models.mark"))
                }
            }
        }
        Spacer(Modifier.height(if (compact) 12.dp else 20.dp))
        Text("Kat", color = Color.White, fontWeight = FontWeight.Bold,
            fontSize = if (compact) 32.sp else 46.sp, letterSpacing = (-1.6).sp,
            modifier = Modifier.clearAndSetSemantics {})
        Spacer(Modifier.height(if (compact) 8.dp else 13.dp))
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            PreparationWave(motion)
            Text(
                if (checking || status.isBlank()) tr("Проверка моделей", "Checking models") else status,
                color = Color.White.copy(alpha = .78f), fontSize = 15.sp,
                fontWeight = FontWeight.Medium, textAlign = TextAlign.Center,
                modifier = Modifier.testTag("processing.status")
            )
        }
        if (longWait && (checking || fraction != null)) {
            Spacer(Modifier.height(12.dp))
            Text(tr("Первая полная проверка моделей может занять некоторое время. При следующих запусках неизменённые файлы проверяются быстрее.","The first full model check can take a while. Unchanged files are checked faster on subsequent launches."), color = Muted, fontSize = 13.sp,
                textAlign = TextAlign.Center, modifier = Modifier.widthIn(max = 340.dp).testTag("models.firstVerificationHint"))
        }
        if (!checking) Spacer(Modifier.height(20.dp))
    }
}

@Composable
private fun PreparationWave(motion: Boolean) {
    val clock = if (motion) rememberInfiniteTransition(label = "preparation").animateFloat(
        initialValue = 0f, targetValue = 2f * kotlin.math.PI.toFloat(),
        animationSpec = infiniteRepeatable(tween(1260, easing = LinearEasing)), label = "wave"
    ) else null
    Canvas(Modifier.size(27.dp, 20.dp)) {
        val width = 3.dp.toPx()
        val time = clock?.value ?: 0f
        repeat(5) { i ->
            val amplitude = .5f + .5f * sin(time + i * .95f)
            val h = (2f + 13f * amplitude).dp.toPx() / 2
            val x = width * (.5f + 2 * i)
            drawLine(KatAccent, androidx.compose.ui.geometry.Offset(x, center.y - h),
                androidx.compose.ui.geometry.Offset(x, center.y + h), width, androidx.compose.ui.graphics.StrokeCap.Round)
        }
    }
}
