package org.tundraclans.game

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Paint
import android.graphics.RuntimeShader
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import androidx.annotation.RequiresApi
import androidx.compose.foundation.Canvas
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay

/**
 * One passing light over the distant sky. The painting itself remains the complete scene and has no
 * dependency on GPU shaders or animation support.
 */
@Composable
internal fun NorthernLight(enabled: Boolean, modifier: Modifier = Modifier) {
    if (!enabled || Build.VERSION.SDK_INT < 33) return
    HardwareLight(modifier)
}

@RequiresApi(33)
@Composable
private fun HardwareLight(modifier: Modifier) {
    val context = LocalContext.current
    val power =
        remember(context) { context.getSystemService(Context.POWER_SERVICE) as PowerManager }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val shader =
        remember {
            runCatching {
                RuntimeShader(
                    """
                    uniform float2 bounds;
                    uniform float progress;
                    half4 main(float2 pos) {
                        float2 uv = pos / bounds;
                        float arch = 0.21 + 0.07 * sin(uv.x * 5.0 + progress * 2.6);
                        float veil = exp(-12.0 * abs(uv.y - arch));
                        float edge = exp(-3.2 * abs(uv.x - (1.45 * progress - 0.20)));
                        float alpha = 0.23 * veil * edge * sin(3.14159 * progress);
                        return half4(half3(0.64, 0.94, 0.76) * half(alpha), half(alpha));
                    }
                    """
                        .trimIndent()
                )
            }
                .getOrNull()
        } ?: return
    val paint = remember(shader) { Paint().apply { this.shader = shader } }
    var started by rememberSaveable { mutableStateOf(false) }
    var frame by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(lifecycle, power) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            if (started || power.isPowerSaveMode || !ValueAnimator.areAnimatorsEnabled())
                return@repeatOnLifecycle
            started = true
            val begin = SystemClock.elapsedRealtime()
            try {
                while (true) {
                    val progress = (SystemClock.elapsedRealtime() - begin) / 5400f
                    if (
                        progress >= 1f ||
                            power.isPowerSaveMode ||
                            !ValueAnimator.areAnimatorsEnabled()
                    )
                        break
                    frame = progress
                    delay(42)
                }
            } finally {
                frame = 0f
            }
        }
    }
    Canvas(modifier) {
        val t = frame
        if (t <= 0f || size.width <= 0f || size.height <= 0f) return@Canvas
        drawIntoCanvas { target ->
            val c = target.nativeCanvas
            if (c.isHardwareAccelerated) {
                shader.setFloatUniform("bounds", size.width, size.height)
                shader.setFloatUniform("progress", t)
                c.drawRect(0f, 0f, size.width, size.height, paint)
            }
        }
    }
}
