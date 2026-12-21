package com.devjoe.kingtv

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.PlayerView
import coil.compose.AsyncImage
import kotlinx.coroutines.delay

data class Entry(val title: String, val url: String, val logo: String?, val kind: Kind)

/** Fila de reprodução compartilhada com as telas (evita limite de tamanho do Intent). */
object PlayQueue {
    var entries: List<Entry> = emptyList()
    var index: Int = 0

    fun start(context: Context, entries: List<Entry>, index: Int) {
        this.entries = entries
        this.index = index
        context.startActivity(Intent(context, PlayerActivity::class.java))
    }
}

@OptIn(UnstableApi::class)
class PlayerActivity : ComponentActivity() {
    private lateinit var player: ExoPlayer
    private lateinit var playerView: PlayerView
    private var index by mutableIntStateOf(0)
    private var drawer by mutableStateOf(false)
    private var pinFor by mutableStateOf<Int?>(null)
    private var banner by mutableStateOf<String?>(null)
    private var okLongFired = false
    private val handler = Handler(Looper.getMainLooper())
    private val tick = object : Runnable {
        override fun run() {
            saveProgress()
            handler.postDelayed(this, 5000)
        }
    }

    private val current: Entry? get() = PlayQueue.entries.getOrNull(index)
    private val isLive: Boolean get() = current?.kind == Kind.LIVE

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Store.init(this)
        Perf.init(this)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        index = PlayQueue.index

        val http = DefaultHttpDataSource.Factory()
            .setUserAgent("KingTV/1.0 (Android)")
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(20_000)
            .setReadTimeoutMs(30_000)
        val pb = ExoPlayer.Builder(this)
            .setRenderersFactory(DefaultRenderersFactory(this).setEnableDecoderFallback(true))
            .setMediaSourceFactory(DefaultMediaSourceFactory(http))
            .setSeekBackIncrementMs(10_000)
            .setSeekForwardIncrementMs(10_000)
        if (Perf.low) {
            // Box com pouca RAM: buffer pequeno para não estourar a memória.
            pb.setLoadControl(
                androidx.media3.exoplayer.DefaultLoadControl.Builder()
                    .setBufferDurationsMs(10_000, 25_000, 1_500, 3_000)
                    .setTargetBufferBytes(12 * 1024 * 1024)
                    .build()
            )
        }
        player = pb.build()
        playerView = PlayerView(this).apply {
            player = this@PlayerActivity.player
            keepScreenOn = true
            setShowBuffering(PlayerView.SHOW_BUFFERING_ALWAYS)
            controllerShowTimeoutMs = 3500
            isFocusable = true
            isFocusableInTouchMode = true
        }

        player.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_ENDED && !isLive) {
                    current?.let { Store.finish(it.url, it.title, it.logo, it.kind) }
                    if (index + 1 < PlayQueue.entries.size) step(1) else finish()
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                val url = current?.url ?: return
                val playing = player.currentMediaItem?.localConfiguration?.uri.toString()
                if (url.endsWith(".ts") && playing == url) {
                    // Ao vivo: se o .ts falhar, tenta HLS.
                    player.setMediaItem(MediaItem.fromUri(Uri.parse(url.removeSuffix(".ts") + ".m3u8")))
                    player.prepare()
                    player.play()
                } else {
                    banner = "Não foi possível reproduzir este conteúdo."
                }
            }
        })

        setContent {
            MaterialTheme(colorScheme = darkColorScheme(primary = Accent, background = Color.Black)) {
                PlayerUi()
            }
        }
        play()
    }

    // ------------------------------------------------------------ reprodução

    private fun play() {
        val e = current ?: return finish()
        val saved = if (e.kind == Kind.LIVE) null else Store.get(e.url)?.takeIf { it.resumable }
        player.setMediaItem(MediaItem.fromUri(Uri.parse(e.url)), saved?.position ?: C.TIME_UNSET)
        player.prepare()
        player.play()
        banner = if (saved != null) "${e.title}  ·  continuando de ${clock(saved.position)}" else e.title
    }

    private fun saveProgress() {
        val e = current ?: return
        if (e.kind == Kind.LIVE) return
        val dur = player.duration
        val pos = player.currentPosition
        if (dur == C.TIME_UNSET || dur <= 0 || pos <= 0) return
        Store.record(e.url, e.title, e.logo, e.kind, pos, dur)
    }

    private fun jumpTo(i: Int) {
        val size = PlayQueue.entries.size
        if (size == 0) return
        val target = (i + size) % size
        val e = PlayQueue.entries[target]
        if (e.kind == Kind.LIVE && Store.requiresPin(e.url)) {
            pinFor = target
            return
        }
        saveProgress()
        index = target
        PlayQueue.index = index
        play()
    }

    private fun step(delta: Int) {
        if (PlayQueue.entries.size < 2) return
        jumpTo(index + delta)
    }

    private fun liveItem(e: Entry) = Item(e.url, e.title, e.logo, e.url, Kind.LIVE)

    private fun toggleFavoriteCurrent() {
        val e = current ?: return
        val item = liveItem(e)
        Store.toggleFavorite(item)
        banner = if (Store.isFavorite(item)) "★  ${e.title} adicionado aos favoritos" else "${e.title} removido dos favoritos"
    }

    // ------------------------------------------------------------ controle remoto

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (isLive && !drawer) {
            when (event.keyCode) {
                KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> {
                    // OK: um toque abre a lista de canais; segurar favorita o canal atual.
                    if (event.action == KeyEvent.ACTION_DOWN) {
                        if (event.repeatCount == 0) okLongFired = false
                        else if (!okLongFired && (event.isLongPress || event.eventTime - event.downTime >= 600)) {
                            okLongFired = true
                            toggleFavoriteCurrent()
                        }
                    } else if (event.action == KeyEvent.ACTION_UP && !okLongFired) {
                        drawer = true
                    }
                    return true
                }
                KeyEvent.KEYCODE_DPAD_LEFT -> {
                    if (event.action == KeyEvent.ACTION_DOWN) drawer = true
                    return true
                }
                KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_CHANNEL_UP, KeyEvent.KEYCODE_PAGE_UP -> {
                    if (event.action == KeyEvent.ACTION_DOWN) step(-1)
                    return true
                }
                KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_CHANNEL_DOWN, KeyEvent.KEYCODE_PAGE_DOWN -> {
                    if (event.action == KeyEvent.ACTION_DOWN) step(1)
                    return true
                }
            }
        } else if (!isLive && !drawer && event.action == KeyEvent.ACTION_DOWN) {
            when (event.keyCode) {
                KeyEvent.KEYCODE_MEDIA_NEXT -> { step(1); return true }
                KeyEvent.KEYCODE_MEDIA_PREVIOUS -> { step(-1); return true }
            }
        }
        return super.dispatchKeyEvent(event)
    }

    // ------------------------------------------------------------ interface

    @Composable
    private fun PlayerUi() {
        val live = isLive
        LaunchedEffect(banner) {
            if (banner != null) {
                delay(3500)
                banner = null
            }
        }
        LaunchedEffect(live) { if (!live) runCatching { playerView.requestFocus() } }

        pinFor?.let { target ->
            VerifyPinDialog(
                title = "Canal bloqueado",
                onOk = {
                    PlayQueue.entries.getOrNull(target)?.let { Store.sessionUnlocked += it.url }
                    pinFor = null
                    drawer = false
                    jumpTo(target)
                },
                onDismiss = { pinFor = null }
            )
        }
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            AndroidView(
                factory = { playerView },
                modifier = Modifier.fillMaxSize(),
                update = { it.useController = !live }
            )
            AnimatedVisibility(
                visible = banner != null, modifier = Modifier.align(Alignment.TopStart),
                enter = fadeIn(), exit = fadeOut()
            ) {
                Text(
                    banner.orEmpty(),
                    Modifier.padding(28.dp).clip(RoundedCornerShape(12.dp)).background(Color(0xCC090713))
                        .border(1.dp, Color(0x22FFFFFF), RoundedCornerShape(12.dp))
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                    maxLines = 2, overflow = TextOverflow.Ellipsis
                )
            }
            AnimatedVisibility(
                visible = drawer && live,
                enter = slideInHorizontally { -it } + fadeIn(),
                exit = slideOutHorizontally { -it } + fadeOut()
            ) {
                ChannelDrawer(
                    entries = PlayQueue.entries, currentIndex = index,
                    onPick = { jumpTo(it); drawer = false },
                    onFavoriteCurrent = { toggleFavoriteCurrent() },
                    onToggle = { i -> PlayQueue.entries.getOrNull(i)?.let { Store.toggleFavorite(liveItem(it)) } },
                    onClose = { drawer = false }
                )
            }
        }
    }

    // ------------------------------------------------------------ ciclo de vida

    override fun onStart() {
        super.onStart()
        handler.postDelayed(tick, 5000)
        if (::player.isInitialized) player.play()
    }

    override fun onStop() {
        super.onStop()
        handler.removeCallbacks(tick)
        saveProgress()
        player.pause()
    }

    override fun onDestroy() {
        Store.sessionUnlocked.clear()
        handler.removeCallbacks(tick)
        player.release()
        super.onDestroy()
    }
}

@Composable
private fun ChannelDrawer(
    entries: List<Entry>,
    currentIndex: Int,
    onPick: (Int) -> Unit,
    onFavoriteCurrent: () -> Unit,
    onToggle: (Int) -> Unit,
    onClose: () -> Unit,
) {
    val listState = rememberLazyListState()
    val focus = remember { FocusRequester() }
    val current = entries.getOrNull(currentIndex)
    BackHandler(onBack = onClose)

    LaunchedEffect(Unit) {
        listState.scrollToItem((currentIndex - 2).coerceAtLeast(0))
        delay(80)
        runCatching { focus.requestFocus() }
    }

    Column(
        Modifier.fillMaxHeight().width(330.dp)
            .background(Color(0xF0090713))
            .border(1.dp, Color(0x14FFFFFF))
            .padding(horizontal = 16.dp, vertical = 18.dp)
    ) {
        Text("Canais", color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
        Text("Segure OK para favoritar", color = Dim, fontSize = 12.sp, modifier = Modifier.padding(top = 2.dp, bottom = 12.dp))
        if (current != null) {
            val fav = Store.isFavorite(Item(current.url, current.title, current.logo, current.url, Kind.LIVE))
            TvButton(
                if (fav) "★  Nos favoritos" else "☆  Favoritar canal atual",
                Modifier.fillMaxWidth(), centerText = true, onClick = onFavoriteCurrent
            )
            Spacer(Modifier.size(12.dp))
        }
        LazyColumn(state = listState, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            itemsIndexed(entries, key = { i, e -> "${e.url}#$i" }) { i, e ->
                val isCurrent = i == currentIndex
                val fav = Store.isFavorite(Item(e.url, e.title, e.logo, e.url, Kind.LIVE))
                Focusable(
                    Modifier.fillMaxWidth(), selected = isCurrent, corner = 10.dp, grow = 1.02f,
                    focusRequester = if (isCurrent) focus else null,
                    onLongClick = { onToggle(i) }, onClick = { onPick(i) }
                ) {
                    Row(Modifier.padding(horizontal = 10.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        AsyncImage(e.logo, null, Modifier.size(width = 46.dp, height = 28.dp), contentScale = ContentScale.Fit)
                        Spacer(Modifier.width(10.dp))
                        Text(
                            e.title, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis,
                            color = Color.White, fontSize = 13.sp,
                            fontWeight = if (isCurrent) FontWeight.Bold else FontWeight.Normal
                        )
                        if (Store.isLocked(e.url)) LockBadge(Modifier.padding(start = 6.dp), 14.dp)
                        if (fav) Text("★", color = Gold, fontSize = 13.sp, modifier = Modifier.padding(start = 6.dp))
                        if (isCurrent) Text("●", color = Accent, fontSize = 11.sp, modifier = Modifier.padding(start = 6.dp))
                    }
                }
            }
        }
    }
}
