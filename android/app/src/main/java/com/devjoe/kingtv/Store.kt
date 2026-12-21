package com.devjoe.kingtv

import android.content.Context
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import org.json.JSONArray
import org.json.JSONObject

/** Chave estável de um item: a URL quando existe, senão o id (séries). */
val Item.key: String get() = url ?: id

data class Watch(
    val key: String,
    val title: String,
    val logo: String?,
    val kind: Kind,
    val position: Long,
    val duration: Long,
    val watched: Boolean,
    val updatedAt: Long,
) {
    val fraction: Float get() = if (duration > 0) (position.toFloat() / duration).coerceIn(0f, 1f) else 0f
    val resumable: Boolean get() = !watched && position > 15_000 && duration > 0
}

/** Progresso de reprodução (assistido / continuar de onde parou) e favoritos, salvos no aparelho. */
object Store {
    private const val PREFS = "king_tv_store"
    private const val MAX_HISTORY = 300
    private lateinit var appContext: Context

    private val history = mutableStateMapOf<String, Watch>()
    val favorites = mutableStateListOf<Item>()

    /** Canais bloqueados com senha (controle parental). */
    val locked = mutableStateListOf<Item>()

    /** Canais já liberados com a senha enquanto o player está aberto. */
    val sessionUnlocked = mutableSetOf<String>()

    fun init(context: Context) {
        if (::appContext.isInitialized) return
        appContext = context.applicationContext
        val p = appContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        runCatching {
            val arr = JSONArray(p.getString("history", "[]"))
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val w = Watch(
                    o.getString("key"), o.getString("title"), o.optString("logo").ifBlank { null },
                    Kind.valueOf(o.getString("kind")), o.optLong("pos"), o.optLong("dur"),
                    o.optBoolean("watched"), o.optLong("at")
                )
                history[w.key] = w
            }
        }
        runCatching {
            val arr = JSONArray(p.getString("locked", "[]"))
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                locked += Item(
                    o.getString("id"), o.getString("name"), o.optString("logo").ifBlank { null },
                    o.optString("url").ifBlank { null }, Kind.valueOf(o.getString("kind")), null
                )
            }
        }
        runCatching {
            val arr = JSONArray(p.getString("favorites", "[]"))
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                favorites += Item(
                    o.getString("id"), o.getString("name"), o.optString("logo").ifBlank { null },
                    o.optString("url").ifBlank { null }, Kind.valueOf(o.getString("kind")),
                    o.optInt("series", -1).takeIf { it >= 0 }
                )
            }
        }
    }

    fun get(key: String): Watch? = history[key]
    fun isWatched(key: String): Boolean = history[key]?.watched == true

    fun continueWatching(): List<Watch> = history.values
        .filter { it.kind != Kind.LIVE && it.resumable }
        .sortedByDescending { it.updatedAt }
        .take(30)

    /** Chamado pelo player a cada poucos segundos e ao sair. */
    fun record(key: String, title: String, logo: String?, kind: Kind, position: Long, duration: Long) {
        val old = history[key]
        val done = duration > 0 && position >= duration * 0.92
        history[key] = Watch(
            key, title, logo, kind,
            position = if (done) 0 else position,
            duration = duration,
            watched = old?.watched == true || done,
            updatedAt = System.currentTimeMillis(),
        )
        persistHistory()
    }

    fun finish(key: String, title: String, logo: String?, kind: Kind) {
        history[key] = Watch(key, title, logo, kind, 0, history[key]?.duration ?: 0, true, System.currentTimeMillis())
        persistHistory()
    }

    fun setWatched(key: String, title: String, logo: String?, kind: Kind, watched: Boolean) {
        val old = history[key]
        history[key] = Watch(
            key, title, logo, kind, position = 0, duration = old?.duration ?: 0,
            watched = watched, updatedAt = System.currentTimeMillis()
        )
        persistHistory()
    }

    fun isLocked(key: String): Boolean = locked.any { it.key == key }
    fun requiresPin(key: String): Boolean = isLocked(key) && key !in sessionUnlocked

    fun toggleLock(item: Item) {
        val i = locked.indexOfFirst { it.key == item.key }
        if (i >= 0) locked.removeAt(i) else locked.add(item)
        val arr = JSONArray()
        locked.forEach {
            arr.put(JSONObject().put("id", it.id).put("name", it.name).put("logo", it.logo ?: "").put("url", it.url ?: "").put("kind", it.kind.name))
        }
        prefs().edit().putString("locked", arr.toString()).apply()
    }

    fun checkPin(pin: String): Boolean = pin == (prefs().getString("pin", null) ?: "0000")
    fun pinIsDefault(): Boolean = !prefs().getBoolean("pin_changed", false)
    fun setPin(pin: String) { prefs().edit().putString("pin", pin).putBoolean("pin_changed", true).apply() }

    fun isFavorite(item: Item): Boolean = favorites.any { it.key == item.key }

    fun toggleFavorite(item: Item) {
        val i = favorites.indexOfFirst { it.key == item.key }
        if (i >= 0) favorites.removeAt(i) else favorites.add(0, item)
        val arr = JSONArray()
        favorites.forEach {
            arr.put(
                JSONObject().put("id", it.id).put("name", it.name).put("logo", it.logo ?: "")
                    .put("url", it.url ?: "").put("kind", it.kind.name).put("series", it.seriesId ?: -1)
            )
        }
        prefs().edit().putString("favorites", arr.toString()).apply()
    }

    private fun persistHistory() {
        val newest = history.values.sortedByDescending { it.updatedAt }.take(MAX_HISTORY)
        if (history.size > MAX_HISTORY + 50) {
            val keep = newest.map { it.key }.toSet()
            history.keys.filter { it !in keep }.forEach { history.remove(it) }
        }
        val arr = JSONArray()
        newest.forEach {
            arr.put(
                JSONObject().put("key", it.key).put("title", it.title).put("logo", it.logo ?: "")
                    .put("kind", it.kind.name).put("pos", it.position).put("dur", it.duration)
                    .put("watched", it.watched).put("at", it.updatedAt)
            )
        }
        prefs().edit().putString("history", arr.toString()).apply()
    }

    private fun prefs() = appContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
