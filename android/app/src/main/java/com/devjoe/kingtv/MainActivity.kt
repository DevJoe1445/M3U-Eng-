package com.devjoe.kingtv

import android.content.Context
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import coil.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Date

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Store.init(this)
        Perf.init(this)
        if (Perf.low) {
            // Cache de imagens enxuto em aparelhos com pouca memória.
            coil.Coil.setImageLoader(
                coil.ImageLoader.Builder(this)
                    .memoryCache { coil.memory.MemoryCache.Builder(this).maxSizePercent(0.12).build() }
                    .allowRgb565(true).crossfade(false).build()
            )
        }
        val bootPrefs = getSharedPreferences("king_tv_boot", Context.MODE_PRIVATE)
        BootGuard.fails = bootPrefs.getInt("fails", 0)
        bootPrefs.edit().putInt("fails", BootGuard.fails + 1).apply()
        val mac = DeviceMac.get(this)
        setContent {
            MaterialTheme(colorScheme = darkColorScheme(primary = Accent, background = Ink, surface = CardColor)) {
                Box(Modifier.fillMaxSize().background(ScreenBackdrop)) { App(mac) }
            }
        }
    }
}

// ---------------------------------------------------------------- Estado do app

/** Se o app fechou ao carregar duas vezes seguidas, para de carregar sozinho e mostra o login. */
private object BootGuard {
    var fails = 0
    fun reset(c: Context) {
        fails = 0
        c.getSharedPreferences("king_tv_boot", Context.MODE_PRIVATE).edit().putInt("fails", 0).apply()
    }
}

private sealed interface Screen {
    data object Splash : Screen
    data object Activation : Screen
    data object Login : Screen
    data object Loading : Screen
    data object Browse : Screen
}

private object ActivationCache {
    private const val PREFS = "king_tv_activation"
    fun save(c: Context, a: Activation) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
        .putString("status", a.status).putLong("expires", a.expiresAt?.time ?: 0L).apply()

    fun load(c: Context): Activation? {
        val p = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val status = p.getString("status", null) ?: return null
        val exp = p.getLong("expires", 0L)
        return Activation(status, if (exp > 0) Date(exp) else null)
    }
}

private fun friendly(e: Throwable): String = when {
    e is OutOfMemoryError -> "Este aparelho ficou sem memória para carregar a lista. Tente recarregar."
    e is java.net.UnknownHostException || e is java.net.ConnectException || e is java.net.SocketTimeoutException ->
        "Não foi possível conectar ao servidor. Confira a internet e tente novamente."
    e.message?.contains("inválid") == true -> e.message!!
    else -> "Não foi possível carregar a lista. Confira os dados e tente novamente."
}

@Composable
private fun App(mac: String) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    // Se o aparelho já estava ativo e há lista salva, abre direto carregando; a conferência roda em segundo plano.
    val cachedActivation = remember { ActivationCache.load(context)?.takeIf { it.isValid } }
    var source by remember { mutableStateOf(Source.load(context)) }
    val guardTripped = remember { BootGuard.fails >= 2 }
    var guardHandled by remember { mutableStateOf(false) }
    var screen by remember {
        mutableStateOf<Screen>(
            when {
                guardTripped && cachedActivation != null && !source.isEmpty -> Screen.Login
                guardTripped -> Screen.Splash
                cachedActivation != null && !source.isEmpty -> Screen.Loading
                else -> Screen.Splash
            }
        )
    }
    var activation by remember { mutableStateOf<Activation?>(cachedActivation) }
    var activationMessage by remember { mutableStateOf("Verificando...") }
    var checking by remember { mutableStateOf(true) }
    var library by remember { mutableStateOf<Library?>(null) }
    var loadError by remember {
        mutableStateOf<String?>(if (guardTripped) "O app fechou ao carregar a lista. Toque em Entrar para tentar de novo." else null)
    }

    suspend fun checkActivation() {
        checking = true
        try {
            val result = withContext(Dispatchers.IO) { SupabaseActivation.check(mac) }
            ActivationCache.save(context, result)
            activation = result
            activationMessage = when {
                result.status == "blocked" -> "Acesso suspenso"
                result.status != "active" -> "Ative seu aparelho"
                !result.isValid -> "Sua assinatura venceu"
                else -> "Ativado"
            }
        } catch (e: Exception) {
            // Sem internet: usa a última ativação conhecida, se ainda estiver no prazo.
            val cached = ActivationCache.load(context)
            activation = cached?.takeIf { it.isValid }
            activationMessage = if (cached?.isValid == true) "Ativado" else "Não foi possível verificar agora"
        }
        checking = false
        val valid = activation?.isValid == true
        // Login cadastrado pelo revendedor para este MAC: entra sozinho, sem tela de login.
        var autoLogin = false
        if (valid) {
            val managed = try {
                withContext(Dispatchers.IO) { SupabaseActivation.login(mac) }
            } catch (_: Exception) {
                null
            }
            if (managed != null && (managed.server != source.server || managed.user != source.user || managed.pass != source.pass)) {
                Source.save(context, managed)
                source = managed
                autoLogin = true
            }
        }
        if (valid && (screen == Screen.Activation || screen == Screen.Splash || autoLogin)) {
            screen = when {
                source.isEmpty -> Screen.Login
                // O app fechou duas vezes ao carregar: não entra sozinho de novo, abre o login.
                guardTripped && !guardHandled -> {
                    guardHandled = true
                    BootGuard.reset(context)
                    loadError = "O app fechou ao carregar a lista. Toque em Entrar para tentar de novo."
                    Screen.Login
                }
                else -> Screen.Loading
            }
        }
        if (!valid) screen = Screen.Activation
    }

    LaunchedEffect(Unit) {
        while (true) {
            checkActivation()
            delay(if (activation?.isValid == true) 30 * 60_000L else 20_000L)
        }
    }

    LaunchedEffect(guardTripped) {
        if (guardTripped && screen == Screen.Login) { guardHandled = true; BootGuard.reset(context) }
    }
    LaunchedEffect(screen) {
        if (screen == Screen.Browse) BootGuard.reset(context)
        if (screen == Screen.Loading) {
            loadError = null
            try {
                library = withContext(Dispatchers.IO) { loadLibrary(source) }
                screen = Screen.Browse
            } catch (e: Throwable) {
                loadError = friendly(e)
                screen = Screen.Login
            }
        }
    }

    when (screen) {
        Screen.Splash, Screen.Loading -> Centered {
            Logo(170.dp)
            Spacer(Modifier.height(18.dp))
            CircularProgressIndicator(Modifier.size(30.dp), color = Accent, strokeWidth = 3.dp)
        }
        Screen.Activation -> ActivationScreen(mac, activationMessage, activation, checking) {
            scope.launch { checkActivation() }
        }
        Screen.Login -> LoginScreen(mac, source, loadError, canGoBack = library != null, onBack = {
            screen = Screen.Browse
        }) { newSource ->
            Source.save(context, newSource)
            source = newSource
            screen = Screen.Loading
        }
        Screen.Browse -> library?.let { lib ->
            BrowseScreen(
                library = lib, source = source, mac = mac, activation = activation,
                onChangeList = { screen = Screen.Login },
                onReload = { screen = Screen.Loading },
            )
        }
    }
}

// ---------------------------------------------------------------- Ativação

@Composable
private fun ActivationScreen(mac: String, title: String, activation: Activation?, checking: Boolean, onRetry: () -> Unit) {
    val focus = remember { FocusRequester() }
    val blocked = activation?.status == "blocked"
    val expired = activation != null && activation.status == "active" && !activation.isValid
    val hint = when {
        blocked -> "Entre em contato com o seu revendedor para regularizar o acesso."
        expired -> "Venceu em ${formatDate(activation?.expiresAt)}. Peça a renovação ao seu revendedor."
        else -> "Informe o MAC abaixo ao seu revendedor para liberar o acesso."
    }
    Row(
        Modifier.fillMaxSize().padding(horizontal = 64.dp, vertical = 28.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(Modifier.weight(0.85f), contentAlignment = Alignment.Center) { Logo(300.dp) }
        Spacer(Modifier.width(32.dp))
        Column(Modifier.weight(1.15f), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(title, fontSize = 28.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold, color = Color.White, textAlign = TextAlign.Center)
            Spacer(Modifier.height(8.dp))
            Text(hint, fontSize = 15.sp, color = Dim, textAlign = TextAlign.Center)
            Spacer(Modifier.height(24.dp))
            Column(
                Modifier.clip(RoundedCornerShape(18.dp)).background(Color(0x1FFFFFFF))
                    .border(1.dp, Color(0x33FFFFFF), RoundedCornerShape(18.dp))
                    .padding(horizontal = 32.dp, vertical = 18.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text("MAC DO APARELHO", fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = Gold, letterSpacing = 3.sp)
                Spacer(Modifier.height(4.dp))
                Text(
                    mac, fontSize = 30.sp, maxLines = 1, softWrap = false,
                    fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, color = Color.White
                )
            }
            Spacer(Modifier.height(22.dp))
            TvButton(if (checking) "Verificando..." else "Verificar ativação", primary = true, focusRequester = focus, onClick = onRetry)
            Spacer(Modifier.height(10.dp))
            Box(Modifier.height(22.dp), contentAlignment = Alignment.Center) {
                if (checking) CircularProgressIndicator(Modifier.size(18.dp), color = Accent, strokeWidth = 2.dp)
            }
            Spacer(Modifier.height(4.dp))
            Text("A tela é liberada automaticamente após a ativação.", fontSize = 12.sp, color = Dim, textAlign = TextAlign.Center)
        }
    }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
}

// ---------------------------------------------------------------- Login

@Composable
private fun LoginScreen(
    mac: String,
    current: Source,
    error: String?,
    canGoBack: Boolean,
    onBack: () -> Unit,
    onSubmit: (Source) -> Unit,
) {
    var services by remember { mutableStateOf<List<Service>?>(null) }
    var selected by remember { mutableStateOf<Service?>(null) }
    var pickerOpen by remember { mutableStateOf(false) }
    var reload by remember { mutableIntStateOf(0) }
    var user by remember { mutableStateOf(current.user) }
    var pass by remember { mutableStateOf(current.pass) }
    var formError by remember { mutableStateOf<String?>(null) }
    val first = remember { FocusRequester() }
    BackHandler(enabled = canGoBack, onBack = onBack)

    LaunchedEffect(reload) {
        services = null
        val list = try {
            withContext(Dispatchers.IO) { SupabaseActivation.services(mac) }
        } catch (_: Exception) {
            emptyList()
        }
        services = list
        selected = list.firstOrNull { it.name == current.service } ?: list.firstOrNull { it.dns == current.server }
            ?: list.singleOrNull()
        delay(60)
        runCatching { first.requestFocus() }
    }

    val fieldShape = RoundedCornerShape(12.dp)
    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedBorderColor = Accent, unfocusedBorderColor = Color(0x33FFFFFF),
        focusedTextColor = Color.White, unfocusedTextColor = Color.White,
        focusedLabelColor = Color(0xFFC9A6FF), unfocusedLabelColor = Dim, cursorColor = Accent,
        focusedContainerColor = Color(0x1AFFFFFF), unfocusedContainerColor = Color(0x0DFFFFFF)
    )

    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(
            Modifier.width(430.dp)
                .verticalScroll(rememberScrollState())
                .clip(RoundedCornerShape(24.dp))
                .background(Color(0x99130D2A))
                .border(1.dp, Color(0x22FFFFFF), RoundedCornerShape(24.dp))
                .padding(horizontal = 36.dp, vertical = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Logo(96.dp)
            Spacer(Modifier.height(6.dp))
            Text("Bem-vindo", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = Color.White)
            Text("Entre com o seu acesso", fontSize = 13.sp, color = Dim)
            Spacer(Modifier.height(16.dp))

            val list = services
            when {
                list == null -> Row(Modifier.height(48.dp), verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(Modifier.size(18.dp), color = Accent, strokeWidth = 2.dp)
                    Spacer(Modifier.width(10.dp))
                    Text("Carregando serviços...", color = Dim, fontSize = 14.sp)
                }
                list.isEmpty() -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        "Nenhum serviço disponível no momento.\nTente novamente ou fale com o seu revendedor.",
                        color = Dim, fontSize = 14.sp, textAlign = TextAlign.Center
                    )
                    Spacer(Modifier.height(12.dp))
                    TvButton("Tentar novamente", primary = true, focusRequester = first) { reload++ }
                }
                else -> Focusable(Modifier.fillMaxWidth().height(52.dp), focusRequester = first, onClick = { pickerOpen = true }) {
                    Row(Modifier.fillMaxSize().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("Serviço", fontSize = 11.sp, color = Dim)
                            Text(
                                selected?.name ?: "Selecione o serviço", maxLines = 1, overflow = TextOverflow.Ellipsis,
                                fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                                color = if (selected == null) Dim else Color.White
                            )
                        }
                        Text("▾", fontSize = 18.sp, color = Gold)
                    }
                }
            }

            if (!list.isNullOrEmpty()) {
                Spacer(Modifier.height(10.dp))
                OutlinedTextField(
                    user, { user = it.trim() }, Modifier.fillMaxWidth(), singleLine = true, shape = fieldShape,
                    label = { Text("Usuário") }, colors = fieldColors
                )
                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    pass, { pass = it.trim() }, Modifier.fillMaxWidth(), singleLine = true, shape = fieldShape,
                    label = { Text("Senha") }, colors = fieldColors,
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password)
                )
                val shown = formError ?: error
                if (shown != null) {
                    Spacer(Modifier.height(8.dp))
                    Text(shown, color = Danger, fontSize = 13.sp, textAlign = TextAlign.Center)
                }
                Spacer(Modifier.height(14.dp))
                TvButton("Entrar", Modifier.fillMaxWidth(), primary = true, centerText = true) {
                    formError = null
                    val svc = selected
                    when {
                        svc == null -> formError = "Selecione o serviço."
                        user.isBlank() || pass.isBlank() -> formError = "Informe usuário e senha."
                        else -> onSubmit(Source(svc.dns, user, pass, service = svc.name))
                    }
                }
            }
            if (canGoBack) {
                Spacer(Modifier.height(8.dp))
                TvButton("Voltar", Modifier.fillMaxWidth(), centerText = true, onClick = onBack)
            }
        }
    }

    if (pickerOpen) {
        val pick = remember { FocusRequester() }
        Dialog(onDismissRequest = { pickerOpen = false }) {
            Column(
                Modifier.clip(RoundedCornerShape(20.dp)).background(CardColor)
                    .border(1.dp, Color(0x22FFFFFF), RoundedCornerShape(20.dp))
                    .padding(22.dp).width(360.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text("Escolha o serviço", color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                services.orEmpty().forEachIndexed { i, svc ->
                    TvButton(
                        (if (selected == svc) "●  " else "") + svc.name, Modifier.fillMaxWidth(),
                        focusRequester = if (selected == svc || (selected == null && i == 0)) pick else null,
                        centerText = true
                    ) { selected = svc; pickerOpen = false }
                }
            }
            LaunchedEffect(Unit) { runCatching { pick.requestFocus() } }
        }
    }
}

// ---------------------------------------------------------------- Navegação

@Composable
private fun OptionsDialog(item: Item, onDismiss: () -> Unit) {
    val first = remember { FocusRequester() }
    val canWatch = item.kind != Kind.LIVE && item.url != null
    var step by remember { mutableIntStateOf(0) } // 1 = pedir senha p/ desbloquear, 2 = trocar senha padrão antes de bloquear
    val locked = Store.isLocked(item.key)
    Dialog(onDismissRequest = onDismiss) {
        Column(
            Modifier.clip(RoundedCornerShape(20.dp)).background(CardColor)
                .border(1.dp, Color(0x22FFFFFF), RoundedCornerShape(20.dp)).padding(22.dp).width(340.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Text(item.name, color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            TvButton(
                if (Store.isFavorite(item)) "★  Remover dos favoritos" else "☆  Adicionar aos favoritos",
                Modifier.fillMaxWidth(), focusRequester = first
            ) { Store.toggleFavorite(item); onDismiss() }
            if (item.kind == Kind.LIVE) {
                TvButton(if (locked) "Desbloquear canal" else "Bloquear com senha", Modifier.fillMaxWidth()) {
                    when {
                        locked -> step = 1
                        Store.pinIsDefault() -> step = 2
                        else -> { Store.toggleLock(item); onDismiss() }
                    }
                }
            }
            if (canWatch) {
                val watched = Store.isWatched(item.key)
                TvButton(if (watched) "Marcar como não assistido" else "Marcar como assistido", Modifier.fillMaxWidth()) {
                    Store.setWatched(item.key, item.name, item.logo, item.kind, !watched); onDismiss()
                }
            }
            TvButton("Fechar", Modifier.fillMaxWidth(), onClick = onDismiss)
        }
    }
    if (step == 1) VerifyPinDialog("Desbloquear canal", onOk = { Store.toggleLock(item); onDismiss() }, onDismiss = { step = 0 })
    if (step == 2) ChangePinDialog(forced = true, onDone = { Store.toggleLock(item); onDismiss() }, onDismiss = { step = 0 })
    LaunchedEffect(Unit) { runCatching { first.requestFocus() } }
}

private class Nav(val id: Int, val icon: Int, val label: String)

@Composable
private fun Sidebar(items: List<Nav>, current: Int, onSelect: (Int) -> Unit) {
    val width = 72.dp
    Box(Modifier.fillMaxHeight(), contentAlignment = Alignment.Center) {
    Column(
        Modifier.width(width)
            .clip(RoundedCornerShape(22.dp)).background(Color(0x14FFFFFF))
            .border(1.dp, Color(0x14FFFFFF), RoundedCornerShape(22.dp))
            .padding(horizontal = 8.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { Logo(46.dp) }
        Spacer(Modifier.height(10.dp))
        items.forEach { n ->
            Focusable(Modifier.fillMaxWidth(), selected = current == n.id, corner = 14.dp, grow = 1f, onClick = { onSelect(n.id) }) {
                Box(Modifier.fillMaxWidth().padding(vertical = 12.dp), contentAlignment = Alignment.Center) {
                    Image(
                        painterResource(n.icon), n.label, Modifier.size(26.dp),
                        colorFilter = ColorFilter.tint(if (current == n.id) Gold else Color(0xE6FFFFFF))
                    )
                }
            }
        }
    }
    }
}

@Composable
private fun BrowseScreen(
    library: Library,
    source: Source,
    mac: String,
    activation: Activation?,
    onChangeList: () -> Unit,
    onReload: () -> Unit,
) {
    val context = LocalContext.current
    val nav = remember {
        listOf(
            Nav(0, R.drawable.ic_home, "Início"), Nav(1, R.drawable.ic_live, "TV ao Vivo"),
            Nav(2, R.drawable.ic_movies, "Filmes"), Nav(3, R.drawable.ic_series, "Séries"),
            Nav(5, R.drawable.ic_settings, "Configurações"),
        )
    }
    var section by remember { mutableIntStateOf(0) }
    var openSeries by remember { mutableStateOf<Item?>(null) }
    var openMovie by remember { mutableStateOf<Item?>(null) }
    var menuItem by remember { mutableStateOf<Item?>(null) }
    var pendingPlay by remember { mutableStateOf<Pair<List<Item>, Int>?>(null) }
    val contentFocus = remember { FocusRequester() }

    openSeries?.let { SeriesScreen(it, library, source) { openSeries = null }; return }
    openMovie?.let { MovieScreen(it, source) { openMovie = null }; return }
    BackHandler(enabled = section != 0) { section = 0 }

    fun open(item: Item, queue: List<Item>, index: Int, direct: Boolean) {
        when {
            item.kind == Kind.SERIES -> openSeries = item
            item.kind == Kind.MOVIE && !direct -> openMovie = item
            item.kind == Kind.LIVE -> {
                val live = queue.filter { it.kind == Kind.LIVE }
                val at = live.indexOf(item).coerceAtLeast(0)
                if (Store.requiresPin(item.key)) pendingPlay = live to at else play(context, live, at)
            }
            else -> play(context, listOf(item), 0)
        }
    }

    Row(Modifier.fillMaxSize().padding(start = 36.dp, top = 28.dp, bottom = 28.dp)) {
        Sidebar(nav, section) { section = it }
        Spacer(Modifier.width(24.dp))
        Column(Modifier.weight(1f).fillMaxHeight().padding(end = 36.dp)) {
            when (section) {
                0 -> Dashboard(library, source, activation, contentFocus, onGo = { section = it }, onOpen = ::open, onMenu = { menuItem = it })
                5 -> SettingsScreen(mac, activation, source, contentFocus, onChangeList, onReload)
                else -> {
                    Text(
                        when (section) { 1 -> "TV ao Vivo"; 2 -> "Filmes"; 3 -> "Séries"; else -> "Buscar" },
                        color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold
                    )
                    Spacer(Modifier.height(10.dp))
                    when (section) {
                        1, 2, 3 -> CategoryTab(section, library, source, contentFocus, ::open) { menuItem = it }
                        else -> SearchTab(library, source, contentFocus, ::open) { menuItem = it }
                    }
                }
            }
        }
    }
    menuItem?.let { OptionsDialog(it) { menuItem = null } }
    pendingPlay?.let { (list, at) ->
        VerifyPinDialog(
            title = "Canal bloqueado",
            onOk = { Store.sessionUnlocked += list[at].key; pendingPlay = null; play(context, list, at) },
            onDismiss = { pendingPlay = null }
        )
    }
    LaunchedEffect(section) {
        delay(120)
        runCatching { contentFocus.requestFocus() }
    }
}

private typealias OpenFn = (item: Item, queue: List<Item>, index: Int, direct: Boolean) -> Unit

@Composable
private fun Cards(
    title: String, items: List<Item>, direct: Boolean, onOpen: OpenFn, onMenu: (Item) -> Unit,
) {
    if (items.isEmpty()) return
    SectionTitle(title)
    LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp), contentPadding = PaddingValues(start = 4.dp, end = 24.dp, top = 4.dp, bottom = 6.dp)) {
        itemsIndexed(items, key = { i, it -> "${it.key}#$i" }) { i, item ->
            if (item.kind == Kind.LIVE) {
                ChannelCard(item, Modifier.width(150.dp), { onOpen(item, items, i, direct) }, { onMenu(item) })
            } else {
                PosterCard(item, Modifier.width(110.dp), { onOpen(item, items, i, direct) }, { onMenu(item) })
            }
        }
    }
    Spacer(Modifier.height(14.dp))
}

@Composable
private fun Hero(item: Item, source: Source, focus: FocusRequester, onPlay: () -> Unit, onDetails: () -> Unit) {
    var info by remember(item.id) { mutableStateOf<Info?>(null) }
    LaunchedEffect(item.id) { info = withContext(Dispatchers.IO) { runCatching { loadMovieInfo(source, item) }.getOrNull() } }
    Box(
        Modifier.fillMaxWidth().height(224.dp).clip(RoundedCornerShape(22.dp)).background(CardColor)
            .border(1.dp, Color(0x14FFFFFF), RoundedCornerShape(22.dp))
    ) {
        val backdrop = if (Perf.low) null else info?.backdrop
        AsyncImage(backdrop ?: item.logo, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, alpha = if (backdrop != null) 0.9f else 0.22f)
        Box(
            Modifier.fillMaxSize().background(
                Brush.horizontalGradient(listOf(Color(0xFA090713), Color(0xC7090713), Color(0x1F090713)))
            )
        )
        Column(Modifier.fillMaxHeight().width(500.dp).padding(horizontal = 26.dp, vertical = 14.dp), verticalArrangement = Arrangement.Center) {
            Text("EM DESTAQUE", color = Gold, fontSize = 10.sp, letterSpacing = 2.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(4.dp))
            Text(item.name, color = Color.White, fontSize = 24.sp, lineHeight = 28.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            val meta = metaLine(info)
            if (meta.isNotEmpty()) Text(meta, color = Dim, fontSize = 12.sp, modifier = Modifier.padding(top = 3.dp), maxLines = 1)
            info?.plot?.let {
                Text(it, color = Color(0xCCFFFFFF), fontSize = 12.sp, lineHeight = 17.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp))
            }
            Spacer(Modifier.height(10.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                TvButton("▶  Assistir", primary = true, focusRequester = focus, onClick = onPlay)
                TvButton("Detalhes", onClick = onDetails)
            }
        }
    }
}

@Composable
private fun Dashboard(
    library: Library,
    source: Source,
    activation: Activation?,
    focus: FocusRequester,
    onGo: (Int) -> Unit,
    onOpen: OpenFn,
    onMenu: (Item) -> Unit,
) {
    val continueItems = Store.continueWatching().map { Item(it.key, it.title, it.logo, it.key, it.kind) }
    val favorites = Store.favorites.toList()
    val movies by produceState(emptyList<Item>(), library) {
        value = withContext(Dispatchers.IO) { runCatching { firstItems(source, library.movies, 40) }.getOrDefault(emptyList()) }
    }
    val series by produceState(emptyList<Item>(), library) {
        value = withContext(Dispatchers.IO) { runCatching { firstItems(source, library.series, 40) }.getOrDefault(emptyList()) }
    }
    val featured = remember(movies) {
        val pool = movies.filter { it.logo != null }.take(25)
        pool.getOrNull(((System.currentTimeMillis() / 86_400_000L) % pool.size.coerceAtLeast(1)).toInt())
    }

    LazyColumn(Modifier.fillMaxSize()) {
        item {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Focusable(
                    Modifier.weight(1f).height(40.dp), corner = 20.dp, grow = 1.01f,
                    focusRequester = if (featured == null) focus else null, onClick = { onGo(4) }
                ) {
                    Row(Modifier.fillMaxSize().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("🔍", fontSize = 14.sp)
                        Spacer(Modifier.width(10.dp))
                        Text("Buscar canais, filmes e séries", color = Dim, fontSize = 13.sp)
                    }
                }
                Spacer(Modifier.width(16.dp))
                Column(horizontalAlignment = Alignment.End) {
                    Text("Assinatura até", color = Dim, fontSize = 10.sp)
                    Text(formatDate(activation?.expiresAt), color = Gold, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            Spacer(Modifier.height(14.dp))
            if (featured != null) {
                Hero(featured, source, focus, onPlay = { onOpen(featured, listOf(featured), 0, true) }, onDetails = { onOpen(featured, listOf(featured), 0, false) })
                Spacer(Modifier.height(20.dp))
            }
            Cards("Continuar assistindo", continueItems, true, onOpen, onMenu)
            Cards("Meus favoritos", favorites, false, onOpen, onMenu)
            Cards("Filmes em alta", movies, false, onOpen, onMenu)
            Cards("Séries em alta", series, false, onOpen, onMenu)
        }
    }
}

@Composable
private fun CategoryTab(tab: Int, library: Library, source: Source, focus: FocusRequester, onOpen: OpenFn, onMenu: (Item) -> Unit) {
    var category by remember(tab) { mutableIntStateOf(0) }
    val categories = when (tab) {
        1 -> library.live
        2 -> library.movies
        else -> library.series
    }
    if (categories.isEmpty()) {
        Centered { Text("Nada nesta seção da sua lista.", color = Dim, fontSize = 16.sp) }
        return
    }
    val safe = category.coerceIn(0, categories.lastIndex)
    val cat = categories[safe]
    var loaded by remember(tab, safe) { mutableStateOf<List<Item>?>(if (cat.id == null) cat.items else null) }
    var failed by remember(tab, safe) { mutableStateOf(false) }
    LaunchedEffect(tab, safe) {
        if (cat.id != null) {
            loaded = null
            failed = false
            try {
                loaded = withContext(Dispatchers.IO) { loadCategoryItems(source, cat) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                failed = true
            }
        }
    }
    val items = loaded

    Row(Modifier.fillMaxSize()) {
        LazyColumn(Modifier.width(210.dp).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            itemsIndexed(categories, key = { i, c -> "$tab-$i-${c.name}" }) { i, c ->
                Focusable(
                    Modifier.fillMaxWidth(), selected = i == safe, corner = 10.dp, grow = 1.02f,
                    focusRequester = if (i == safe) focus else null, onClick = { category = i }
                ) {
                    Row(Modifier.padding(horizontal = 12.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            c.name, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis,
                            color = Color.White, fontSize = 13.sp,
                            fontWeight = if (i == safe) FontWeight.SemiBold else FontWeight.Normal
                        )
                        if (c.id == null) Text("${c.items.size}", color = Dim, fontSize = 11.sp)
                    }
                }
            }
        }
        Spacer(Modifier.width(18.dp))
        if (items == null) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                if (failed) Text("Não foi possível carregar esta categoria.", color = Dim, fontSize = 14.sp)
                else CircularProgressIndicator(Modifier.size(28.dp), color = Accent, strokeWidth = 3.dp)
            }
        } else if (tab == 1) {
            LazyVerticalGrid(
                GridCells.Adaptive(138.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(6.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                itemsIndexed(items, key = { i, it -> "${it.id}#$i" }) { i, item ->
                    ChannelCard(item, Modifier, { onOpen(item, items, i, false) }, { onMenu(item) })
                }
            }
        } else {
            LazyVerticalGrid(
                GridCells.Adaptive(112.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(6.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                itemsIndexed(items, key = { i, it -> "${it.id}#$i" }) { i, item ->
                    PosterCard(item, Modifier, { onOpen(item, items, i, false) }, { onMenu(item) })
                }
            }
        }
    }
}

@Composable
private fun SearchTab(library: Library, source: Source, focus: FocusRequester, onOpen: OpenFn, onMenu: (Item) -> Unit) {
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf(emptyList<Item>()) }
    var searching by remember { mutableStateOf(false) }
    val q = query.trim()
    LaunchedEffect(q) {
        results = emptyList()
        searching = false
        if (q.length >= 2) {
            searching = true
            delay(450)
            val found = try {
                withContext(Dispatchers.IO) { searchItems(source, library, q, coroutineContext[Job]) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                emptyList()
            }
            results = found
            searching = false
        }
    }
    OutlinedTextField(
        query, { query = it }, Modifier.fillMaxWidth().focusRequester(focus), singleLine = true, shape = RoundedCornerShape(14.dp),
        label = { Text("Buscar canais, filmes e séries") },
        colors = OutlinedTextFieldDefaults.colors(
            focusedBorderColor = Accent, unfocusedBorderColor = Color(0x33FFFFFF),
            focusedTextColor = Color.White, unfocusedTextColor = Color.White,
            focusedLabelColor = Color(0xFFC9A6FF), unfocusedLabelColor = Dim, cursorColor = Accent,
            focusedContainerColor = Color(0x1AFFFFFF), unfocusedContainerColor = Color(0x0DFFFFFF)
        )
    )
    Spacer(Modifier.height(10.dp))
    when {
        q.length < 2 -> Text("Digite ao menos 2 letras.", color = Dim, fontSize = 14.sp)
        searching -> Row(verticalAlignment = Alignment.CenterVertically) {
            CircularProgressIndicator(Modifier.size(18.dp), color = Accent, strokeWidth = 2.dp)
            Spacer(Modifier.width(10.dp))
            Text("Buscando...", color = Dim, fontSize = 14.sp)
        }
        results.isEmpty() -> Text("Nada encontrado para \"$q\".", color = Dim, fontSize = 15.sp)
        else -> LazyVerticalGrid(
            GridCells.Adaptive(118.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(6.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            itemsIndexed(results, key = { i, it -> "${it.id}#$i" }) { i, item ->
                if (item.kind == Kind.LIVE) ChannelCard(item, Modifier, { onOpen(item, results, i, false) }, { onMenu(item) })
                else PosterCard(item, Modifier, { onOpen(item, results, i, false) }, { onMenu(item) })
            }
        }
    }
}

@Composable
private fun SettingsCard(title: String, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Column(
        modifier.clip(RoundedCornerShape(20.dp)).background(Color(0x14FFFFFF))
            .border(1.dp, Color(0x1AFFFFFF), RoundedCornerShape(20.dp)).padding(horizontal = 22.dp, vertical = 18.dp)
    ) {
        Text(title.uppercase(), color = Gold, fontSize = 11.sp, letterSpacing = 2.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(12.dp))
        content()
    }
}

@Composable
private fun SettingsLine(label: String, value: String, mono: Boolean = false, color: Color = Color.White) {
    Column(Modifier.padding(bottom = 12.dp)) {
        Text(label, color = Dim, fontSize = 11.sp)
        Text(
            value, color = color, fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
            fontFamily = if (mono) FontFamily.Monospace else FontFamily.Default,
            maxLines = 1, overflow = TextOverflow.Ellipsis
        )
    }
}

@Composable
private fun SettingsScreen(
    mac: String, activation: Activation?, source: Source, focus: FocusRequester,
    onChangeList: () -> Unit, onReload: () -> Unit,
) {
    var flow by remember { mutableIntStateOf(0) } // 1 senha, 2 trocar padrão, 3 gerenciar
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(
            Modifier.widthIn(max = 780.dp).verticalScroll(rememberScrollState()),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Text("Configurações", color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold)
            Text("Conta, lista e controle parental", color = Dim, fontSize = 13.sp, modifier = Modifier.padding(top = 2.dp, bottom = 18.dp))
            Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                SettingsCard("Conta", Modifier.weight(1f).fillMaxHeight()) {
                    SettingsLine("MAC do aparelho", mac, mono = true)
                    SettingsLine("Assinatura válida até", formatDate(activation?.expiresAt), color = Gold)
                    SettingsLine("Lista atual", source.service.ifBlank { "Servidor" } + "  ·  " + source.user)
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    SettingsCard("Controle parental", Modifier.fillMaxWidth()) {
                        Text(
                            "Bloqueie canais com senha. Segure o OK sobre um canal e escolha \"Bloquear com senha\".",
                            color = Dim, fontSize = 12.sp, lineHeight = 17.sp
                        )
                        Spacer(Modifier.height(10.dp))
                        TvButton("Gerenciar  (${Store.locked.size} bloqueados)", Modifier.fillMaxWidth(), focusRequester = focus, centerText = true) { flow = 1 }
                    }
                    SettingsCard("Lista", Modifier.fillMaxWidth()) {
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            TvButton("Trocar lista", onClick = onChangeList)
                            TvButton("Recarregar", onClick = onReload)
                        }
                    }
                }
            }
            Text(
                "King TV ${BuildConfig.VERSION_NAME}  ·  Segure o OK sobre um item para favoritar ou marcar como assistido",
                color = Dim, fontSize = 11.sp, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 16.dp)
            )
        }
    }
    when (flow) {
        1 -> VerifyPinDialog("Controle parental", onOk = { flow = if (Store.pinIsDefault()) 2 else 3 }, onDismiss = { flow = 0 })
        2 -> ChangePinDialog(forced = true, onDone = { flow = 3 }, onDismiss = { flow = 0 })
        3 -> ParentalManager(onClose = { flow = 0 })
    }
}

@Composable
private fun ParentalManager(onClose: () -> Unit) {
    var changing by remember { mutableStateOf(false) }
    val first = remember { FocusRequester() }
    Dialog(onDismissRequest = onClose) {
        Column(
            Modifier.width(400.dp).clip(RoundedCornerShape(22.dp)).background(CardColor)
                .border(1.dp, Color(0x22FFFFFF), RoundedCornerShape(22.dp)).padding(22.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Text("Controle parental", color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            TvButton("Alterar senha", Modifier.fillMaxWidth(), focusRequester = first, centerText = true) { changing = true }
            Text("Canais bloqueados", color = Dim, fontSize = 12.sp, modifier = Modifier.padding(top = 6.dp))
            if (Store.locked.isEmpty()) {
                Text("Nenhum canal bloqueado ainda.", color = Dim, fontSize = 13.sp, modifier = Modifier.padding(vertical = 6.dp))
            } else {
                Column(
                    Modifier.heightIn(max = 200.dp).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Store.locked.toList().forEach { ch ->
                        Focusable(Modifier.fillMaxWidth(), corner = 10.dp, grow = 1.02f, onClick = { Store.toggleLock(ch) }) {
                            Row(Modifier.padding(horizontal = 12.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
                                LockBadge(size = 15.dp)
                                Spacer(Modifier.width(10.dp))
                                Text(ch.name, Modifier.weight(1f), color = Color.White, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text("Desbloquear", color = Dim, fontSize = 11.sp)
                            }
                        }
                    }
                }
            }
            TvButton("Fechar", Modifier.fillMaxWidth(), centerText = true, onClick = onClose)
        }
    }
    if (changing) ChangePinDialog(forced = false, onDone = { changing = false }, onDismiss = { changing = false })
    LaunchedEffect(Unit) { runCatching { first.requestFocus() } }
}

// ---------------------------------------------------------------- Filme

private fun metaLine(info: Info?): String = listOfNotNull(
    info?.year, info?.genre?.split(",")?.take(2)?.joinToString(", ") { it.trim() },
    info?.duration, info?.rating?.let { "★ $it" }
).joinToString("   ·   ")

@Composable
private fun Backdrop(url: String?) {
    if (url != null && !Perf.low) {
        AsyncImage(url, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, alpha = 0.32f)
    }
    Box(
        Modifier.fillMaxSize().background(
            Brush.horizontalGradient(listOf(Color(0xF2090713), Color(0xB3090713), Color(0x66090713)))
        )
    )
}

@Composable
private fun MovieScreen(movie: Item, source: Source, onBack: () -> Unit) {
    val context = LocalContext.current
    val first = remember { FocusRequester() }
    var info by remember { mutableStateOf<Info?>(null) }
    BackHandler(onBack = onBack)
    LaunchedEffect(movie.id) { info = withContext(Dispatchers.IO) { runCatching { loadMovieInfo(source, movie) }.getOrNull() } }

    val watch = Store.get(movie.key)
    val watched = watch?.watched == true
    val resumable = watch?.resumable == true

    Box(Modifier.fillMaxSize()) {
        Backdrop(info?.backdrop)
        Row(Modifier.fillMaxSize().padding(horizontal = 48.dp, vertical = 26.dp), verticalAlignment = Alignment.CenterVertically) {
            AsyncImage(
                movie.logo, null,
                Modifier.width(158.dp).aspectRatio(2f / 3f).clip(RoundedCornerShape(14.dp)).background(CardColor)
                    .border(1.dp, Color(0x22FFFFFF), RoundedCornerShape(14.dp)),
                contentScale = ContentScale.Crop
            )
            Spacer(Modifier.width(32.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(movie.name, color = Color.White, fontSize = 26.sp, lineHeight = 31.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                val meta = metaLine(info)
                Text(
                    when {
                        watched -> "✓ Assistido" + if (meta.isNotEmpty()) "   ·   $meta" else ""
                        resumable -> "Parou em ${clock(watch!!.position)} de ${clock(watch.duration)}" + if (meta.isNotEmpty()) "   ·   $meta" else ""
                        else -> meta.ifEmpty { "Filme" }
                    },
                    color = if (watched) Success else Dim, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis
                )
                info?.plot?.let {
                    Text(it, color = Color(0xCCFFFFFF), fontSize = 13.sp, lineHeight = 19.sp, maxLines = 5, overflow = TextOverflow.Ellipsis)
                }
                info?.cast?.let {
                    Text("Elenco: $it", color = Dim, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                info?.director?.let {
                    Text("Direção: $it", color = Dim, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Spacer(Modifier.height(4.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (resumable) {
                        TvButton("▶  Continuar de ${clock(watch!!.position)}", primary = true, focusRequester = first) { play(context, listOf(movie), 0) }
                        TvButton("Do início") {
                            Store.setWatched(movie.key, movie.name, movie.logo, movie.kind, false)
                            play(context, listOf(movie), 0)
                        }
                    } else {
                        TvButton(if (watched) "▶  Assistir novamente" else "▶  Assistir", primary = true, focusRequester = first) { play(context, listOf(movie), 0) }
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    TvButton(if (watched) "✓  Assistido" else "Marcar assistido") {
                        Store.setWatched(movie.key, movie.name, movie.logo, movie.kind, !watched)
                    }
                    TvButton(if (Store.isFavorite(movie)) "★  Favorito" else "☆  Favoritar") { Store.toggleFavorite(movie) }
                    TvButton("Voltar", onClick = onBack)
                }
            }
        }
    }
    LaunchedEffect(Unit) { runCatching { first.requestFocus() } }
}

// ---------------------------------------------------------------- Série

@Composable
private fun SeriesScreen(series: Item, library: Library, source: Source, onBack: () -> Unit) {
    val context = LocalContext.current
    var info by remember { mutableStateOf<Info?>(null) }
    var episodes by remember { mutableStateOf<List<Episode>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var season by remember { mutableIntStateOf(-1) }
    val firstButton = remember { FocusRequester() }
    BackHandler(onBack = onBack)

    LaunchedEffect(series.id) {
        try {
            val (i, eps) = withContext(Dispatchers.IO) { loadSeriesDetail(source, library, series) }
            info = i
            episodes = eps
        } catch (e: Exception) {
            error = friendly(e)
        }
    }

    val list = episodes
    fun label(ep: Episode) = "${series.name} · T${ep.season} E${ep.number}"
    val nextIndex = list?.indexOfFirst { !Store.isWatched(it.url) }?.takeIf { it >= 0 }
    val allWatched = list != null && list.isNotEmpty() && list.all { Store.isWatched(it.url) }
    val seasons = list?.map { it.season }?.distinct().orEmpty()
    val activeSeason = if (season in seasons) season else (list?.getOrNull(nextIndex ?: 0)?.season ?: seasons.firstOrNull() ?: 1)

    Box(Modifier.fillMaxSize()) {
        Backdrop(info?.backdrop)
        Row(Modifier.fillMaxSize().padding(horizontal = 40.dp, vertical = 22.dp)) {
            Column(Modifier.width(250.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    AsyncImage(
                        series.logo, null,
                        Modifier.width(96.dp).aspectRatio(2f / 3f).clip(RoundedCornerShape(10.dp)).background(CardColor),
                        contentScale = ContentScale.Crop
                    )
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(series.name, color = Color.White, fontSize = 17.sp, lineHeight = 21.sp, fontWeight = FontWeight.Bold, maxLines = 3, overflow = TextOverflow.Ellipsis)
                        val meta = metaLine(info)
                        if (meta.isNotEmpty()) Text(meta, color = Dim, fontSize = 11.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
                    }
                }
                info?.plot?.let {
                    Text(it, color = Color(0xCCFFFFFF), fontSize = 12.sp, lineHeight = 17.sp, maxLines = 6, overflow = TextOverflow.Ellipsis)
                }
                Spacer(Modifier.height(2.dp))
                if (list != null && list.isNotEmpty()) {
                    val idx = nextIndex ?: 0
                    TvButton(
                        if (allWatched) "▶  Rever do início" else "▶  Continuar T${list[idx].season} E${list[idx].number}",
                        Modifier.fillMaxWidth(), primary = true, focusRequester = firstButton, centerText = true
                    ) { PlayQueue.start(context, list.map { Entry(label(it), it.url, series.logo, Kind.SERIES) }, idx) }
                    TvButton(
                        if (allWatched) "Desmarcar todos" else "Marcar todos assistidos", Modifier.fillMaxWidth(), centerText = true
                    ) { list.forEach { Store.setWatched(it.url, label(it), series.logo, Kind.SERIES, !allWatched) } }
                }
                TvButton(if (Store.isFavorite(series)) "★  Favorita" else "☆  Favoritar", Modifier.fillMaxWidth(), centerText = true) {
                    Store.toggleFavorite(series)
                }
                TvButton("Voltar", Modifier.fillMaxWidth(), centerText = true, onClick = onBack)
            }
            Spacer(Modifier.width(28.dp))
            Column(Modifier.weight(1f)) {
                when {
                    error != null -> Text(error!!, color = Danger, fontSize = 15.sp)
                    list == null -> CircularProgressIndicator(Modifier.size(26.dp), color = Accent, strokeWidth = 3.dp)
                    list.isEmpty() -> Text("Nenhum episódio encontrado.", color = Dim, fontSize = 15.sp)
                    else -> {
                        val visible = list.filter { it.season == activeSeason }
                        Text(
                            "${seasons.size} ${if (seasons.size == 1) "temporada" else "temporadas"}  ·  ${list.size} episódios",
                            color = Dim, fontSize = 12.sp, modifier = Modifier.padding(start = 4.dp, bottom = 6.dp)
                        )
                        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(vertical = 4.dp, horizontal = 4.dp)) {
                            itemsIndexed(seasons) { _, s ->
                                val count = list.count { it.season == s }
                                Focusable(selected = s == activeSeason, corner = 18.dp, grow = 1.06f, onClick = { season = s }) {
                                    Text(
                                        "Temporada $s  ·  $count ep.", Modifier.padding(horizontal = 14.dp, vertical = 7.dp),
                                        color = Color.White, fontSize = 13.sp,
                                        fontWeight = if (s == activeSeason) FontWeight.Bold else FontWeight.Medium
                                    )
                                }
                            }
                        }
                        Spacer(Modifier.height(8.dp))
                        LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp), contentPadding = PaddingValues(4.dp)) {
                            itemsIndexed(visible, key = { _, ep -> ep.url }) { _, ep ->
                                val w = Store.get(ep.url)
                                val queueIndex = list.indexOf(ep)
                                Focusable(
                                    Modifier.fillMaxWidth(), corner = 12.dp, grow = 1.02f,
                                    onLongClick = { Store.setWatched(ep.url, label(ep), series.logo, Kind.SERIES, !(w?.watched == true)) },
                                    onClick = {
                                        PlayQueue.start(context, list.map { Entry(label(it), it.url, series.logo, Kind.SERIES) }, queueIndex)
                                    }
                                ) {
                                    Row(Modifier.padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Text("E${ep.number}", Modifier.width(40.dp), color = Color(0xFFC9A6FF), fontWeight = FontWeight.Bold, fontSize = 14.sp)
                                        Column(Modifier.weight(1f)) {
                                            Text(ep.title, maxLines = 1, overflow = TextOverflow.Ellipsis, color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                                            val sub = listOfNotNull(ep.duration, ep.plot?.take(90)).joinToString("  ·  ")
                                            if (sub.isNotEmpty()) Text(sub, color = Dim, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                        }
                                        when {
                                            w?.watched == true -> Text("✓", color = Success, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                            w?.resumable == true -> Text("${(w.fraction * 100).toInt()}%", color = Dim, fontSize = 12.sp)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    LaunchedEffect(list) { if (!list.isNullOrEmpty()) runCatching { firstButton.requestFocus() } }
}
