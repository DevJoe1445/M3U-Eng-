@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)

package com.devjoe.kingtv

import android.content.Context
import android.view.KeyEvent as AndroidKey
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import coil.compose.AsyncImage

// Paleta no mesmo estilo do Diamond TV.
/** Aparelhos com pouca memória (TV box simples): sem zoom animado e sem imagens de fundo grandes. */
object Perf {
    var low = false
    fun init(c: Context) {
        val am = c.getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager
        low = am.isLowRamDevice || am.memoryClass <= 128
    }
}

val Ink = Color(0xFF040209)
val CardColor = Color(0xFF110B20)
val Accent = Color(0xFF8D3DF9)
val Accent2 = Color(0xFF6629D9)
val Gold = Color(0xFFFFC233)
val Dim = Color(0x99FFFFFF)
val Faint = Color(0x14FFFFFF)
val Danger = Color(0xFFFF6B6B)
val Success = Color(0xFF4CD18A)

val ScreenBackdrop = Brush.radialGradient(
    listOf(Color(0xFF170A38), Color(0xFF0A0518), Ink), radius = 1300f
)
val AccentGradient = Brush.linearGradient(listOf(Color(0xFFA85CFF), Accent2))

fun clock(ms: Long): String {
    val s = ms / 1000
    return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s % 3600 / 60, s % 60) else "%d:%02d".format(s / 60, s % 60)
}

fun play(context: Context, items: List<Item>, index: Int) {
    PlayQueue.start(context, items.map { Entry(it.name, it.url.orEmpty(), it.logo, it.kind) }, index)
}

@Composable
fun Logo(size: Dp, modifier: Modifier = Modifier) {
    Image(painterResource(R.drawable.logo), "King TV", modifier.size(size), contentScale = ContentScale.Fit)
}

@Composable
fun Centered(content: @Composable () -> Unit) {
    Column(Modifier.fillMaxSize(), Arrangement.Center, Alignment.CenterHorizontally) { content() }
}

/**
 * Elemento focável pelo controle remoto: cresce suavemente e ganha um aro claro quando selecionado,
 * sem trocar a cor do texto.
 */
@Composable
fun Focusable(
    modifier: Modifier = Modifier,
    selected: Boolean = false,
    primary: Boolean = false,
    corner: Dp = 12.dp,
    grow: Float = 1.04f,
    focusRequester: FocusRequester? = null,
    onLongClick: (() -> Unit)? = null,
    onClick: () -> Unit,
    content: @Composable (focused: Boolean) -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    var longFired by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(
        if (focused && !Perf.low) grow else 1f, spring(dampingRatio = Spring.DampingRatioMediumBouncy, stiffness = Spring.StiffnessMedium),
        label = "focus-scale"
    )
    val shape = RoundedCornerShape(corner)
    val fill: Modifier = when {
        primary -> Modifier.background(AccentGradient)
        focused -> Modifier.background(Color(0x2EFFFFFF))
        selected -> Modifier.background(Accent.copy(alpha = 0.30f))
        else -> Modifier.background(Faint)
    }
    Box(
        modifier
            .zIndex(if (focused) 1f else 0f)
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .let { if (focusRequester != null) it.focusRequester(focusRequester) else it }
            .onFocusChanged { focused = it.isFocused }
            .clip(shape)
            .then(fill)
            .border(if (focused) 2.dp else 1.dp, if (focused) Color.White else Color(0x12FFFFFF), shape)
            .onPreviewKeyEvent { e ->
                // Controle remoto: segurar OK dispara a ação longa; um toque curto é o clique normal.
                val code = e.nativeKeyEvent.keyCode
                val isOk = code == AndroidKey.KEYCODE_DPAD_CENTER || code == AndroidKey.KEYCODE_ENTER ||
                    code == AndroidKey.KEYCODE_NUMPAD_ENTER
                if (onLongClick == null || !isOk) return@onPreviewKeyEvent false
                val n = e.nativeKeyEvent
                when (e.type) {
                    KeyEventType.KeyDown -> {
                        if (n.repeatCount == 0) longFired = false
                        else if (!longFired && (n.isLongPress || n.eventTime - n.downTime >= 500)) {
                            longFired = true
                            onLongClick()
                        }
                        true
                    }
                    KeyEventType.KeyUp -> {
                        if (!longFired) onClick()
                        longFired = false
                        true
                    }
                    else -> false
                }
            }
            .combinedClickable(onClick = onClick, onLongClick = onLongClick)
    ) { content(focused) }
}

@Composable
fun TvButton(
    text: String,
    modifier: Modifier = Modifier,
    primary: Boolean = false,
    focusRequester: FocusRequester? = null,
    centerText: Boolean = false,
    onClick: () -> Unit,
) {
    Focusable(modifier, primary = primary, corner = 12.dp, focusRequester = focusRequester, onClick = onClick) {
        Text(
            text,
            (if (centerText) Modifier.fillMaxWidth() else Modifier).padding(horizontal = 20.dp, vertical = 10.dp),
            textAlign = if (centerText) TextAlign.Center else null,
            color = Color.White, fontWeight = FontWeight600, fontSize = 14.sp, maxLines = 1
        )
    }
}

val FontWeight600 = androidx.compose.ui.text.font.FontWeight.SemiBold

/** Capa com selo de assistido, favorito e barra de progresso. O título fica logo abaixo. */
@Composable
fun PosterCard(item: Item, modifier: Modifier, onClick: () -> Unit, onLong: () -> Unit) {
    val watch = Store.get(item.key)
    val fav = Store.isFavorite(item)
    Column(modifier) {
        Focusable(Modifier.fillMaxWidth(), corner = 12.dp, grow = 1.06f, onClick = onClick, onLongClick = onLong) {
            Box(Modifier.fillMaxWidth().aspectRatio(2f / 3f).background(CardColor)) {
                AsyncImage(item.logo, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                if (watch?.watched == true) {
                    Text(
                        "✓", Modifier.align(Alignment.TopStart).padding(6.dp).size(20.dp).clip(RoundedCornerShape(10.dp))
                            .background(Color(0xE61B8F4A)),
                        color = Color.White, fontSize = 12.sp, fontWeight = FontWeight600, textAlign = TextAlign.Center
                    )
                }
                if (fav) {
                    Text(
                        "★", Modifier.align(Alignment.TopEnd).padding(6.dp).clip(RoundedCornerShape(8.dp))
                            .background(Color(0xB3000000)).padding(horizontal = 6.dp, vertical = 1.dp),
                        color = Gold, fontSize = 12.sp
                    )
                }
                if (watch != null && watch.resumable) {
                    Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(4.dp).background(Color(0x66FFFFFF))) {
                        Box(Modifier.fillMaxWidth(watch.fraction).fillMaxHeight().background(Accent))
                    }
                }
            }
        }
        Text(
            item.name, Modifier.padding(top = 8.dp, start = 2.dp, end = 2.dp), maxLines = 2, overflow = TextOverflow.Ellipsis,
            color = Color(0xE6FFFFFF), fontSize = 12.sp, lineHeight = 15.sp
        )
    }
}

/** Cartão de canal: logo sobre fundo suave e nome embaixo. */
@Composable
fun ChannelCard(item: Item, modifier: Modifier = Modifier, onClick: () -> Unit, onLong: () -> Unit) {
    val fav = Store.isFavorite(item)
    Focusable(modifier.fillMaxWidth(), corner = 14.dp, grow = 1.05f, onClick = onClick, onLongClick = onLong) {
        Column(Modifier.padding(10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Box(
                Modifier.fillMaxWidth().aspectRatio(1.9f).clip(RoundedCornerShape(10.dp)).background(Color(0x0FFFFFFF)),
                contentAlignment = Alignment.Center
            ) {
                AsyncImage(item.logo, null, Modifier.fillMaxSize().padding(10.dp), contentScale = ContentScale.Fit)
                if (fav) {
                    Text("★", Modifier.align(Alignment.TopEnd).padding(5.dp), color = Gold, fontSize = 13.sp)
                }
                if (Store.isLocked(item.key)) LockBadge(Modifier.align(Alignment.TopStart).padding(6.dp), 14.dp)
            }
            Text(
                item.name, Modifier.padding(top = 8.dp).fillMaxWidth(), maxLines = 2, overflow = TextOverflow.Ellipsis,
                color = Color.White, fontSize = 12.sp, lineHeight = 15.sp, textAlign = TextAlign.Center, minLines = 2
            )
        }
    }
}

@Composable
fun SectionTitle(text: String) {
    Text(
        text, Modifier.padding(bottom = 10.dp), color = Color.White, fontSize = 17.sp,
        fontWeight = androidx.compose.ui.text.font.FontWeight.Bold
    )
}
