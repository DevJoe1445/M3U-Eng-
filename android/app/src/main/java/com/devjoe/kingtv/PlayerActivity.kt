package com.devjoe.kingtv

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.KeyEvent
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.TextView
import androidx.annotation.OptIn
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
class PlayerActivity : Activity() {
    private lateinit var player: ExoPlayer
    private lateinit var view: PlayerView
    private lateinit var label: TextView
    private val handler = Handler(Looper.getMainLooper())
    private val hideLabel = Runnable { label.animate().alpha(0f).setDuration(400).start() }
    private val tick = object : Runnable {
        override fun run() {
            saveProgress()
            handler.postDelayed(this, 5000)
        }
    }

    private val current: Entry? get() = PlayQueue.entries.getOrNull(PlayQueue.index)
    private val isLive: Boolean get() = current?.kind == Kind.LIVE

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Store.init(this)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        val http = DefaultHttpDataSource.Factory()
            .setUserAgent("KingTV/1.0 (Android)")
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(20_000)
            .setReadTimeoutMs(30_000)
        player = ExoPlayer.Builder(this)
            .setRenderersFactory(DefaultRenderersFactory(this).setEnableDecoderFallback(true))
            .setMediaSourceFactory(DefaultMediaSourceFactory(http))
            .setSeekBackIncrementMs(10_000)
            .setSeekForwardIncrementMs(10_000)
            .build()

        view = PlayerView(this).apply {
            player = this@PlayerActivity.player
            keepScreenOn = true
            setShowBuffering(PlayerView.SHOW_BUFFERING_ALWAYS)
            controllerShowTimeoutMs = 3500
        }
        label = TextView(this).apply {
            textSize = 22f
            setTextColor(0xFFFFFFFF.toInt())
            setBackgroundColor(0x99000000.toInt())
            setPadding(36, 18, 36, 18)
        }
        setContentView(FrameLayout(this).apply {
            setBackgroundColor(0xFF000000.toInt())
            addView(view)
            addView(label, FrameLayout.LayoutParams(-2, -2, Gravity.TOP or Gravity.START).apply {
                setMargins(48, 36, 0, 0)
            })
        })

        player.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_ENDED && !isLive) {
                    current?.let { Store.finish(it.url, it.title, it.logo, it.kind) }
                    if (PlayQueue.index + 1 < PlayQueue.entries.size) step(1) else finish()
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
                    showLabel("Não foi possível reproduzir este conteúdo.", sticky = true)
                }
            }
        })
        play()
    }

    private fun play() {
        val e = current ?: return finish()
        val saved = if (e.kind == Kind.LIVE) null else Store.get(e.url)?.takeIf { it.resumable }
        player.setMediaItem(MediaItem.fromUri(Uri.parse(e.url)), saved?.position ?: C.TIME_UNSET)
        player.prepare()
        player.play()
        showLabel(if (saved != null) "${e.title}\nContinuando de ${clock(saved.position)}" else e.title)
    }

    private fun clock(ms: Long): String {
        val s = ms / 1000
        return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s % 3600 / 60, s % 60) else "%d:%02d".format(s / 60, s % 60)
    }

    private fun saveProgress() {
        val e = current ?: return
        if (e.kind == Kind.LIVE) return
        val dur = player.duration
        val pos = player.currentPosition
        if (dur == C.TIME_UNSET || dur <= 0 || pos <= 0) return
        Store.record(e.url, e.title, e.logo, e.kind, pos, dur)
    }

    private fun showLabel(text: String, sticky: Boolean = false) {
        label.removeCallbacks(hideLabel)
        label.text = text
        label.alpha = 1f
        if (!sticky) label.postDelayed(hideLabel, 4000)
    }

    private fun step(delta: Int) {
        val size = PlayQueue.entries.size
        if (size < 2) return
        saveProgress()
        PlayQueue.index = (PlayQueue.index + delta + size) % size
        play()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_DOWN && !view.isControllerFullyVisible) {
            when (event.keyCode) {
                KeyEvent.KEYCODE_CHANNEL_UP, KeyEvent.KEYCODE_PAGE_UP -> { step(-1); return true }
                KeyEvent.KEYCODE_CHANNEL_DOWN, KeyEvent.KEYCODE_PAGE_DOWN -> { step(1); return true }
                KeyEvent.KEYCODE_DPAD_UP -> if (isLive) { step(-1); return true }
                KeyEvent.KEYCODE_DPAD_DOWN -> if (isLive) { step(1); return true }
                KeyEvent.KEYCODE_MEDIA_NEXT -> { step(1); return true }
                KeyEvent.KEYCODE_MEDIA_PREVIOUS -> { step(-1); return true }
            }
        }
        return super.dispatchKeyEvent(event)
    }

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
        handler.removeCallbacks(tick)
        player.release()
        super.onDestroy()
    }
}
