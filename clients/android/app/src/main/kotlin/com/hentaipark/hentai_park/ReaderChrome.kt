package com.hentaipark.hentai_park

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt

// 原软件 v0.15.6 阅读器控制层（lib/ui/kit/reader_chrome.dart）的 Android 移植：
// 顶栏从屏幕上方滑入，底栏是浮在内容上的圆角面板并从下方滑入，二者都是覆盖层，不改变阅读布局。
internal val ReaderEmphasized = CubicBezierEasing(0.2f, 0f, 0f, 1f)
internal val ReaderEaseOut = CubicBezierEasing(0f, 0f, 0.58f, 1f)
internal val ReaderEaseOutCubic = CubicBezierEasing(0.215f, 0.61f, 0.355f, 1f)

/** v0.15.6 ReaderChrome 顶栏：遮罩色（Scrims.strong）、标题 + 副标题、返回与右侧动作。 */
@Composable
internal fun ReaderTopBar(
    visible: Boolean,
    title: String,
    subtitle: String?,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    foreground: Color = ParkScrims.onScrim,
    barColor: Color = ParkScrims.strong,
    actions: @Composable RowScope.() -> Unit,
) {
    AnimatedVisibility(
        visible = visible,
        modifier = modifier,
        enter = slideInVertically(animationSpec = tween(250, easing = ReaderEmphasized)) { -it },
        exit = slideOutVertically(animationSpec = tween(250, easing = ReaderEmphasized)) { -it },
    ) {
        Surface(Modifier.fillMaxWidth(), color = barColor, contentColor = foreground) {
            BoxWithConstraints(Modifier.fillMaxWidth().statusBarsPadding()) {
                val density = LocalDensity.current
                val scale = density.fontScale
                // 窄屏或大字体时动作换到第二行，与 v0.15.6 stackActions 判定一致。
                val stack = scale * 14f > 20f || maxWidth.value / scale < 360f
                Column(Modifier.fillMaxWidth()) {
                    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically) {
                        IconButton(onClick = onBack) {
                            Icon(painterResource(R.drawable.back_action), null, tint = foreground)
                        }
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.Center) {
                            Text(title, color = foreground, style = MaterialTheme.typography.titleMedium,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (!subtitle.isNullOrEmpty()) {
                                Text(subtitle, color = foreground.copy(alpha = .7f), style = MaterialTheme.typography.bodySmall,
                                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                        if (!stack) Row(verticalAlignment = Alignment.CenterVertically, content = actions)
                        Spacer(Modifier.width(ParkGap.xs))
                    }
                    if (stack) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End,
                        verticalAlignment = Alignment.CenterVertically, content = actions)
                }
            }
        }
    }
}

/** v0.15.6 ReaderChrome 底栏：浮在内容上的圆角面板（最大宽 720，细边线 + 3dp 阴影），滑入并淡入。 */
@Composable
internal fun ReaderBottomPanel(
    visible: Boolean,
    foreground: Color,
    modifier: Modifier = Modifier,
    barColor: Color = ParkScrims.strong,
    content: @Composable () -> Unit,
) {
    val insetBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    AnimatedVisibility(
        visible = visible,
        modifier = modifier,
        enter = slideInVertically(animationSpec = tween(250, easing = ReaderEmphasized)) { (it * 1.2f).roundToInt() } +
            fadeIn(tween(250, easing = ReaderEaseOutCubic)),
        exit = slideOutVertically(animationSpec = tween(250, easing = ReaderEmphasized)) { (it * 1.2f).roundToInt() } +
            fadeOut(tween(250, easing = ReaderEaseOutCubic)),
    ) {
        Box(
            Modifier.fillMaxWidth()
                .padding(start = ParkGap.s, end = ParkGap.s, bottom = maxOf(insetBottom, ParkGap.s)),
            contentAlignment = Alignment.Center,
        ) {
            Surface(
                modifier = Modifier.widthIn(max = 720.dp).fillMaxWidth(),
                shape = RoundedCornerShape(ParkRadii.large),
                color = foreground.copy(alpha = .06f).compositeOver(barColor),
                border = BorderStroke(.5.dp, foreground.copy(alpha = .1f)),
                shadowElevation = 3.dp,
            ) {
                CompositionLocalProvider(LocalContentColor provides foreground) {
                    Box(Modifier.padding(horizontal = ParkGap.xs, vertical = ParkGap.xs)) { content() }
                }
            }
        }
    }
}

/** v0.15.6 ReaderProgress：上一章 / 页码 / 进度条（4dp 轨道、8dp 圆点）/ 总页数 / 下一章；窄屏两行。 */
@Composable
internal fun ReaderProgress(
    value: Float,
    max: Float,
    foreground: Color,
    onSeek: (Float) -> Unit,
    label: (Float) -> String,
    trailingLabel: String? = null,
    onPrevious: (() -> Unit)? = null,
    onNext: (() -> Unit)? = null,
    previousTooltip: String = "上一章",
    nextTooltip: String = "下一章",
    enabled: Boolean = true,
) {
    var drag by remember { mutableStateOf<Float?>(null) }
    val fg = foreground
    val shown = (drag ?: value).coerceIn(0f, max)
    val textStyle = MaterialTheme.typography.labelLarge.copy(color = fg, fontFeatureSettings = "tnum")
    val sliderEnabled = enabled && max > 0f
    val previous: @Composable () -> Unit = {
        IconButton(
            onClick = { onPrevious?.invoke() },
            enabled = onPrevious != null,
            colors = IconButtonDefaults.iconButtonColors(contentColor = fg, disabledContentColor = fg.copy(alpha = .25f)),
        ) { Icon(painterResource(R.drawable.previous_chapter), previousTooltip) }
    }
    val next: @Composable () -> Unit = {
        IconButton(
            onClick = { onNext?.invoke() },
            enabled = onNext != null,
            colors = IconButtonDefaults.iconButtonColors(contentColor = fg, disabledContentColor = fg.copy(alpha = .25f)),
        ) { Icon(painterResource(R.drawable.next_chapter), nextTooltip) }
    }
    // 自绘进度条：4dp 圆头轨道 + 16dp 圆点（8dp 半径），仅松手时提交 onSeek（v0.15.6 onChangeEnd）。
    val slider: @Composable () -> Unit = {
        val range = if (max <= 0f) 1f else max
        val activeColor = if (sliderEnabled) fg else fg.copy(alpha = .25f)
        val inactiveColor = fg.copy(alpha = if (sliderEnabled) .2f else .12f)
        Box(
            Modifier.fillMaxWidth().height(48.dp)
                .pointerInput(sliderEnabled, range, max) {
                    if (!sliderEnabled) return@pointerInput
                    awaitEachGesture {
                        val down = awaitFirstDown()
                        fun at(x: Float) = (x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f) * range
                        var latest = at(down.position.x)
                        drag = latest
                        down.consume()
                        while (true) {
                            val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                            if (!change.pressed) break
                            latest = at(change.position.x)
                            drag = latest
                            change.consume()
                        }
                        drag = null
                        if (max > 0f) onSeek(latest)
                    }
                }
                .drawBehind {
                    val cy = size.height / 2f
                    val radius = 8.dp.toPx()
                    val left = radius
                    val right = size.width - radius
                    val span = (right - left).coerceAtLeast(1f)
                    val fraction = (shown / range).coerceIn(0f, 1f)
                    val active = left + span * fraction
                    val stroke = 4.dp.toPx()
                    drawLine(inactiveColor, Offset(left, cy), Offset(right, cy), strokeWidth = stroke, cap = StrokeCap.Round)
                    drawLine(activeColor, Offset(left, cy), Offset(active, cy), strokeWidth = stroke, cap = StrokeCap.Round)
                    drawCircle(activeColor, radius = radius, center = Offset(active, cy))
                }
        )
    }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val compact = maxWidth.value / LocalDensity.current.fontScale < 360f
        if (compact) {
            Column(Modifier.fillMaxWidth()) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(label(shown), style = textStyle)
                    if (trailingLabel != null) {
                        Spacer(Modifier.width(ParkGap.m))
                        Text(trailingLabel, style = textStyle.copy(color = fg.copy(alpha = .6f)))
                    }
                }
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    previous()
                    Box(Modifier.weight(1f)) { slider() }
                    next()
                }
            }
        } else {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                previous()
                Text(label(shown), style = textStyle)
                Box(Modifier.weight(1f)) { slider() }
                if (trailingLabel != null) Text(trailingLabel, style = textStyle.copy(color = fg.copy(alpha = .6f)))
                next()
            }
        }
    }
}

/** v0.15.6 ReaderBadge：控制层隐藏时显示的胶囊页码（Scrims.medium 背景、labelSmall、等宽数字）。 */
@Composable
internal fun ReaderBadge(label: String) {
    Box(
        Modifier.clip(RoundedCornerShape(50)).background(ParkScrims.medium)
            .padding(horizontal = 10.dp, vertical = 3.dp),
    ) {
        Text(label, color = ParkScrims.onScrim,
            style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum", fontWeight = FontWeight.Normal))
    }
}