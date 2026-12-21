package com.devjoe.kingtv

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

// ---------------------------------------------------------------- Ativação

data class Service(val name: String, val dns: String)

data class Activation(val status: String, val expiresAt: Date?) {
    val isValid: Boolean get() = status == "active" && expiresAt?.after(Date()) == true
}

object SupabaseActivation {
    fun check(mac: String): Activation {
        val baseUrl = BuildConfig.SUPABASE_URL.trimEnd('/')
        val key = BuildConfig.SUPABASE_ANON_KEY
        require(baseUrl.isNotBlank() && key.isNotBlank()) { "O King TV ainda não foi conectado ao Supabase." }
        val body = JSONObject().put("p_device_id", mac)
        val result = rpc(baseUrl, key, "register_device", body)
        val row = (result as? JSONArray)?.optJSONObject(0) ?: (result as? JSONObject)
        return Activation(
            status = row?.optString("status").takeUnless { it.isNullOrBlank() } ?: "pending",
            expiresAt = parseIso(row?.optString("expires_at"))
        )
    }

    fun services(mac: String): List<Service> {
        val baseUrl = BuildConfig.SUPABASE_URL.trimEnd('/')
        val key = BuildConfig.SUPABASE_ANON_KEY
        val result = rpc(baseUrl, key, "get_services", JSONObject().put("p_device_id", mac))
        val arr = result as? JSONArray ?: return emptyList()
        return (0 until arr.length()).mapNotNull { i ->
            arr.optJSONObject(i)?.let { Service(it.optString("name"), it.optString("dns")) }
                ?.takeIf { it.name.isNotBlank() && it.dns.isNotBlank() }
        }
    }

    /** Login cadastrado pelo revendedor para este aparelho (null se não houver). */
    fun login(mac: String): Source? {
        val baseUrl = BuildConfig.SUPABASE_URL.trimEnd('/')
        val key = BuildConfig.SUPABASE_ANON_KEY
        val result = rpc(baseUrl, key, "get_device_login", JSONObject().put("p_device_id", mac))
        val row = (result as? JSONArray)?.optJSONObject(0) ?: return null
        val dns = row.optString("dns"); val user = row.optString("username"); val pass = row.optString("password")
        if (dns.isBlank() || user.isBlank() || pass.isBlank()) return null
        return Source(dns, user, pass, service = row.optString("label").ifBlank { "Servidor" })
    }

    private fun rpc(baseUrl: String, key: String, function: String, body: JSONObject): Any {
        val conn = URL("$baseUrl/rest/v1/rpc/$function").openConnection() as HttpURLConnection
        try {
            conn.requestMethod = "POST"
            conn.connectTimeout = 12_000
            conn.readTimeout = 12_000
            conn.doOutput = true
            conn.setRequestProperty("apikey", key)
            if (!key.startsWith("sb_")) conn.setRequestProperty("Authorization", "Bearer $key")
            conn.setRequestProperty("Content-Type", "application/json")
            conn.outputStream.use { it.write(body.toString().toByteArray()) }
            val code = conn.responseCode
            val text = (if (code in 200..299) conn.inputStream else conn.errorStream)
                ?.bufferedReader()?.use { it.readText() }.orEmpty()
            check(code in 200..299) { "Servidor de ativação respondeu HTTP $code: $text" }
            if (text.isBlank()) return JSONObject()
            return if (text.trimStart().startsWith("[")) JSONArray(text) else JSONObject(text)
        } finally {
            conn.disconnect()
        }
    }
}

fun parseIso(value: String?): Date? {
    if (value.isNullOrBlank() || value == "null") return null
    return try {
        val normalized = value
            .replace(' ', 'T')
            .replace(Regex("\\.\\d+(?=[+-]|Z|$)"), "")
            .replace("Z", "+0000")
            .replace(Regex("([+-]\\d{2}):?(\\d{2})$"), "$1$2")
            .replace(Regex("([+-]\\d{2})$"), "$100")
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssZ", Locale.US).parse(normalized)
    } catch (_: Exception) {
        null
    }
}

fun formatDate(date: Date?): String =
    date?.let { SimpleDateFormat("dd/MM/yyyy HH:mm", Locale("pt", "BR")).format(it) } ?: "-"

// ---------------------------------------------------------------- Modelos

enum class Kind { LIVE, MOVIE, SERIES }

data class Item(
    val id: String,
    val name: String,
    val logo: String?,
    val url: String?,
    val kind: Kind,
    val seriesId: Int? = null,
)

data class Category(val name: String, val items: List<Item>)

data class Episode(
    val title: String, val season: Int, val number: Int, val url: String,
    val plot: String? = null, val duration: String? = null,
)

/** Detalhes de filme/série (sinopse etc.), quando o servidor informa. */
data class Info(
    val plot: String? = null, val genre: String? = null, val year: String? = null,
    val rating: String? = null, val duration: String? = null,
    val director: String? = null, val cast: String? = null, val backdrop: String? = null,
)

data class Library(
    val live: List<Category>,
    val movies: List<Category>,
    val series: List<Category>,
    val m3uEpisodes: Map<String, List<Episode>> = emptyMap(),
)

/** Lista salva no aparelho: Xtream (DNS + usuário + senha) ou URL M3U. */
data class Source(
    val server: String = "", val user: String = "", val pass: String = "", val m3u: String = "",
    val service: String = "",
) {
    val isXtream: Boolean get() = server.isNotBlank() && user.isNotBlank()
    val isEmpty: Boolean get() = !isXtream && m3u.isBlank()

    companion object {
        private const val PREFS = "king_tv_source"
        fun load(c: Context): Source {
            val p = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            return Source(
                p.getString("server", "")!!, p.getString("user", "")!!,
                p.getString("pass", "")!!, p.getString("m3u", "")!!, p.getString("service", "")!!
            )
        }

        fun save(c: Context, s: Source) {
            c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString("server", s.server).putString("user", s.user)
                .putString("pass", s.pass).putString("m3u", s.m3u).putString("service", s.service).apply()
        }
    }
}

// ---------------------------------------------------------------- HTTP

private const val USER_AGENT = "KingTV/1.0 (Android)"

fun httpGet(url: String, timeout: Int = 60_000): String {
    val conn = URL(url).openConnection() as HttpURLConnection
    try {
        conn.connectTimeout = 20_000
        conn.readTimeout = timeout
        conn.instanceFollowRedirects = true
        conn.setRequestProperty("User-Agent", USER_AGENT)
        val code = conn.responseCode
        if (code == 401 || code == 403) error("Usuário ou senha inválidos.")
        check(code in 200..299) { "O servidor respondeu HTTP $code." }
        return conn.inputStream.bufferedReader().use { it.readText() }
    } finally {
        conn.disconnect()
    }
}

// ---------------------------------------------------------------- Xtream

class Xtream(server: String, user: String, pass: String) {
    val base: String = normalize(server)
    val user = user.trim()
    val pass = pass.trim()
    private val eu get() = URLEncoder.encode(user, "UTF-8")
    private val ep get() = URLEncoder.encode(pass, "UTF-8")

    companion object {
        fun normalize(server: String): String {
            var t = server.trim()
            if (!t.startsWith("http://", true) && !t.startsWith("https://", true)) t = "http://$t"
            t = t.substringBefore('?').substringBefore('#')
            if (t.lowercase().endsWith(".php")) t = t.substringBeforeLast('/')
            return t.trimEnd('/')
        }

        /** Reconhece http://dns/get.php?username=X&password=Y */
        fun fromM3U(url: String): Xtream? {
            val u = url.trim()
            if (!u.substringBefore('?').lowercase().endsWith("get.php")) return null
            val q = u.substringAfter('?', "").split('&').associate {
                it.substringBefore('=').lowercase() to java.net.URLDecoder.decode(it.substringAfter('=', ""), "UTF-8")
            }
            val user = q["username"].orEmpty()
            val pass = q["password"].orEmpty()
            if (user.isBlank() || pass.isBlank()) return null
            return Xtream(u.substringBefore('?'), user, pass)
        }
    }

    private fun api(action: String?, extra: String = ""): String {
        val a = action?.let { "&action=$it" } ?: ""
        return httpGet("$base/player_api.php?username=$eu&password=$ep$a$extra")
    }

    fun authenticate() {
        val root = try {
            JSONObject(api(null))
        } catch (e: org.json.JSONException) {
            error("Resposta inválida do servidor. Confira o DNS.")
        }
        val info = root.optJSONObject("user_info") ?: error("Usuário ou senha inválidos.")
        if (info.optString("auth") == "0") error("Usuário ou senha inválidos.")
        val status = info.optString("status")
        if (status.isNotBlank() && !status.equals("Active", true)) error("Conta IPTV: $status")
    }

    private fun categories(json: String): List<Pair<String, String>> = arr(json).objects().map {
        it.optString("category_id") to (it.optString("category_name").ifBlank { "Sem nome" })
    }

    private fun group(cats: List<Pair<String, String>>, items: List<Pair<String, Item>>): List<Category> {
        val byCat = items.groupBy({ it.first }, { it.second })
        val known = cats.map { it.first }.toSet()
        val result = cats.mapNotNull { (id, name) -> byCat[id]?.let { Category(name, it) } }.toMutableList()
        val others = items.filter { it.first !in known }.map { it.second }
        if (others.isNotEmpty()) result += Category("Outros", others)
        return result
    }

    fun load(): Library {
        val live = arr(api("get_live_streams")).objects().mapNotNull { d ->
            val id = d.optString("stream_id").ifBlank { return@mapNotNull null }
            d.optString("category_id") to Item(
                "l$id", d.optString("name").ifBlank { "Canal $id" }, d.optString("stream_icon").ifBlank { null },
                "$base/live/$eu/$ep/$id.ts", Kind.LIVE
            )
        }
        val movies = arr(api("get_vod_streams")).objects().mapNotNull { d ->
            val id = d.optString("stream_id").ifBlank { return@mapNotNull null }
            val ext = d.optString("container_extension").ifBlank { "mp4" }
            d.optString("category_id") to Item(
                "v$id", d.optString("name").ifBlank { "Filme $id" }, d.optString("stream_icon").ifBlank { null },
                "$base/movie/$eu/$ep/$id.$ext", Kind.MOVIE
            )
        }
        val series = arr(api("get_series")).objects().mapNotNull { d ->
            val id = d.optString("series_id").toIntOrNull() ?: return@mapNotNull null
            d.optString("category_id") to Item(
                "s$id", d.optString("name").ifBlank { "Série $id" }, d.optString("cover").ifBlank { null },
                null, Kind.SERIES, seriesId = id
            )
        }
        return Library(
            live = group(categories(api("get_live_categories")), live),
            movies = group(categories(api("get_vod_categories")), movies),
            series = group(categories(api("get_series_categories")), series),
        )
    }

    private fun infoFrom(o: JSONObject?): Info? {
        o ?: return null
        fun str(vararg keys: String): String? = keys.firstNotNullOfOrNull { k ->
            o.optString(k).trim().takeIf { it.isNotBlank() && it != "null" }
        }
        val backdrop = when (val bp = o.opt("backdrop_path")) {
            is JSONArray -> bp.optString(0)
            is String -> bp
            else -> null
        }?.takeIf { it.isNotBlank() && it != "null" }
        val rating = str("rating", "rating_5based")?.takeIf { (it.toDoubleOrNull() ?: 0.0) > 0.0 }
        val info = Info(
            plot = str("plot", "description"),
            genre = str("genre"),
            year = str("releasedate", "releaseDate", "release_date", "year")?.let { Regex("\\d{4}").find(it)?.value },
            rating = rating,
            duration = str("duration", "episode_run_time")?.takeIf { it != "00:00:00" && it != "0" },
            director = str("director"),
            cast = str("cast"),
            backdrop = backdrop,
        )
        return info.takeIf { it != Info() }
    }

    fun vodInfo(streamId: String): Info? = try {
        infoFrom(JSONObject(api("get_vod_info", "&vod_id=$streamId")).optJSONObject("info"))
    } catch (_: Exception) {
        null
    }

    fun seriesDetail(seriesId: Int): Pair<Info?, List<Episode>> {
        val root = JSONObject(api("get_series_info", "&series_id=$seriesId"))
        val result = mutableListOf<Episode>()
        fun add(seasonKey: String, list: JSONArray?) {
            list?.objects()?.forEach { e ->
                val id = e.optString("id").ifBlank { return@forEach }
                val season = e.optString("season").toIntOrNull() ?: seasonKey.toIntOrNull() ?: 1
                val num = e.optString("episode_num").toIntOrNull() ?: (result.size + 1)
                val ext = e.optString("container_extension").ifBlank { "mp4" }
                val inf = e.optJSONObject("info")
                result += Episode(
                    e.optString("title").ifBlank { "Episódio $num" }, season, num,
                    "$base/series/$eu/$ep/$id.$ext",
                    plot = inf?.optString("plot")?.takeIf { it.isNotBlank() && it != "null" },
                    duration = inf?.optString("duration")?.takeIf { it.isNotBlank() && it != "null" && it != "00:00:00" },
                )
            }
        }
        when (val eps = root.opt("episodes")) {
            is JSONObject -> eps.keys().forEach { add(it, eps.optJSONArray(it)) }
            is JSONArray -> for (i in 0 until eps.length()) add("${i + 1}", eps.optJSONArray(i))
        }
        return infoFrom(root.optJSONObject("info")) to result.sortedWith(compareBy({ it.season }, { it.number }))
    }
}

private fun arr(json: String): JSONArray = try {
    JSONArray(json)
} catch (_: Exception) {
    JSONArray()
}

private fun JSONArray.objects(): List<JSONObject> = (0 until length()).mapNotNull { optJSONObject(it) }

// ---------------------------------------------------------------- M3U

object M3U {
    private val attr = Regex("""([A-Za-z0-9_\-]+)\s*=\s*"([^"]*)"""")
    private val episodeRx = Regex("""^(.*?)[\s\-_.:|]*S(\d{1,2})\s*[\-_.]?\s*E(\d{1,3})""", RegexOption.IGNORE_CASE)

    fun load(url: String): Library = build(httpGet(url, 180_000))

    private fun title(line: String): String {
        var quoted = false
        line.forEachIndexed { i, c ->
            if (c == '"') quoted = !quoted else if (c == ',' && !quoted) return line.substring(i + 1).trim()
        }
        return ""
    }

    private fun kind(url: String, group: String, name: String): Kind {
        val u = url.lowercase()
        if ("/series/" in u) return Kind.SERIES
        if ("/movie/" in u || "/movies/" in u) return Kind.MOVIE
        val g = java.text.Normalizer.normalize(group.lowercase(), java.text.Normalizer.Form.NFD)
            .replace(Regex("\\p{M}"), "")
        if (listOf("serie", "temporada", "season", "dorama").any { it in g }) return Kind.SERIES
        if (listOf("filme", "movie", "vod", "cinema", "lancamento").any { it in g }) return Kind.MOVIE
        if (episodeRx.containsMatchIn(name)) return Kind.SERIES
        val path = u.substringBefore('?')
        if (listOf(".mp4", ".mkv", ".avi", ".mov", ".m4v").any { path.endsWith(it) }) return Kind.MOVIE
        return Kind.LIVE
    }

    fun build(text: String): Library {
        val live = mutableListOf<Pair<String, Item>>()
        val movies = mutableListOf<Pair<String, Item>>()
        val shows = LinkedHashMap<String, Pair<String, Item>>()
        val episodes = HashMap<String, MutableList<Episode>>()
        var attrs = emptyMap<String, String>()
        var name: String? = null
        var group: String? = null
        var index = 0

        text.lineSequence().map { it.trim() }.filter { it.isNotEmpty() }.forEach { line ->
            when {
                line.startsWith("#EXTINF") -> {
                    attrs = attr.findAll(line).associate { it.groupValues[1].lowercase() to it.groupValues[2] }
                    name = title(line)
                    group = attrs["group-title"]
                }
                line.startsWith("#EXTGRP:") -> group = line.substring(8).trim()
                line.startsWith("#") -> Unit
                else -> {
                    val n = name.orEmpty().ifBlank { attrs["tvg-name"].orEmpty() }.ifBlank { line }
                    val g = group.orEmpty().ifBlank { "Sem grupo" }
                    val logo = attrs["tvg-logo"]?.ifBlank { null }
                    val id = "m${index++}"
                    when (kind(line, g, n)) {
                        Kind.LIVE -> live += g to Item(id, n, logo, line, Kind.LIVE)
                        Kind.MOVIE -> movies += g to Item(id, n, logo, line, Kind.MOVIE)
                        Kind.SERIES -> {
                            val m = episodeRx.find(n)
                            val show = m?.groupValues?.get(1)?.trim(' ', '-', '_', '.', ':', '|')?.ifBlank { null } ?: n
                            val key = "show:$g|$show"
                            shows.getOrPut(key) { g to Item(key, show, logo, null, Kind.SERIES) }
                            val list = episodes.getOrPut(key) { mutableListOf() }
                            list += Episode(
                                n, m?.groupValues?.get(2)?.toIntOrNull() ?: 1,
                                m?.groupValues?.get(3)?.toIntOrNull() ?: (list.size + 1), line
                            )
                        }
                    }
                    attrs = emptyMap(); name = null; group = null
                }
            }
        }
        fun grouped(list: List<Pair<String, Item>>) =
            list.groupBy({ it.first }, { it.second }).map { (g, items) -> Category(g, items) }
        return Library(
            grouped(live), grouped(movies), grouped(shows.values.toList()),
            episodes.mapValues { (_, v) -> v.sortedWith(compareBy({ it.season }, { it.number })) }
        )
    }
}

fun loadLibrary(source: Source): Library {
    val xtream = when {
        source.isXtream -> Xtream(source.server, source.user, source.pass)
        else -> Xtream.fromM3U(source.m3u)
    }
    if (xtream != null) {
        xtream.authenticate()
        return xtream.load()
    }
    return M3U.load(source.m3u)
}

private fun xtreamOf(source: Source): Xtream? =
    if (source.isXtream) Xtream(source.server, source.user, source.pass) else Xtream.fromM3U(source.m3u)

fun loadSeriesDetail(source: Source, library: Library, item: Item): Pair<Info?, List<Episode>> {
    library.m3uEpisodes[item.id]?.let { return null to it }
    val id = item.seriesId ?: return null to emptyList()
    return xtreamOf(source)?.seriesDetail(id) ?: (null to emptyList())
}

fun loadMovieInfo(source: Source, item: Item): Info? {
    if (!item.id.startsWith("v")) return null
    return xtreamOf(source)?.vodInfo(item.id.substring(1))
}
