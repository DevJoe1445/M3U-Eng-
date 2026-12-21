@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)

package com.devjoe.kingtv

import android.content.Context
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Date

private val Gold = Color(0xFFF5C542)
private val Bg = Color(0xFF05050C)
private val Panel = Color(0xFF14142A)
private val Muted = Color(0xFF9C9CB8)
private val Danger = Color(0xFFFF6B6B)
private val Backdrop = Brush.radialGradient(
    listOf(Color(0xFF241552), Color(0xFF0A0A1C), Bg), radius = 1500f
)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Store.init(this)
        val mac = DeviceMac.get(this)
        setContent {
            MaterialTheme(colorScheme = darkColorScheme(primary = Gold, background = Bg, surface = Panel)) {
                Box(Modifier.fillMaxSize().background(Backdrop)) { App(mac) }
            }
        }
    }
}

// ---------------------------------------------------------------- Estado do app

private sealed interface Screen {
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

private fun friendly(e: Exception): String = when {
    e is java.net.UnknownHostException || e is java.net.ConnectException || e is java.net.SocketTimeoutException ->
        "Não foi possível conectar ao servidor. Confira a internet e tente novamente."
    e.message?.contains("inválid") == true -> e.message!!
    else -> "Não foi possível carregar a lista. Confira os dados e tente novamente."
}

@Composable
private fun App(mac: String) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var screen by remember { mutableStateOf<Screen>(Screen.Activation) }
    var activation by remember { mutableStateOf<Activation?>(null) }
    var activationMessage by remember { mutableStateOf("Verificando...") }
    var checking by remember { mutableStateOf(true) }
    var source by remember { mutableStateOf(Source.load(context)) }
    var library by remember { mutableStateOf<Library?>(null) }
    var loadError by remember { mutableStateOf<String?>(null) }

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
        if (valid && screen == Screen.Activation) screen = if (source.isEmpty) Screen.Login else Screen.Loading
        if (!valid) screen = Screen.Activation
    }

    LaunchedEffect(Unit) {
        while (true) {
            checkActivation()
            delay(if (activation?.isValid == true) 30 * 60_000L else 20_000L)
        }
    }

    LaunchedEffect(screen) {
        if (screen == Screen.Loading) {
            loadError = null
            try {
                library = withContext(Dispatchers.IO) { loadLibrary(source) }
                screen = Screen.Browse
            } catch (e: Exception) {
                loadError = friendly(e)
                screen = Screen.Login
            }
        }
    }

    when (screen) {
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
        Screen.Loading -> Centered {
            Logo(160.dp)
            Spacer(Modifier.height(16.dp))
            CircularProgressIndicator(color = Gold)
            Spacer(Modifier.height(20.dp))
            Text("Carregando sua lista...", fontSize = 22.sp, color = Color.White)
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

// ---------------------------------------------------------------- Componentes

@Composable
private fun Centered(content: @Composable () -> Unit) {
    Column(
        Modifier.fillMaxSize(),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally
    ) { content() }
}

@Composable
private fun Logo(size: Dp, modifier: Modifier = Modifier) {
    Image(painterResource(R.drawable.logo), "King TV", modifier.size(size), contentScale = ContentScale.Fit)
}

/** Elemento focável pelo controle remoto, com destaque dourado quando selecionado. */
@Composable
private fun Focusable(
    modifier: Modifier = Modifier,
    selected: Boolean = false,
    focusRequester: FocusRequester? = null,
    onLongClick: (() -> Unit)? = null,
    onClick: () -> Unit,
    content: @Composable (focused: Boolean) -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(14.dp)
    Box(
        modifier
            .let { if (focusRequester != null) it.focusRequester(focusRequester) else it }
            .onFocusChanged { focused = it.isFocused }
            .clip(shape)
            .background(
                when {
                    focused -> Gold
                    selected -> Color(0xFF2A2060)
                    else -> Panel.copy(alpha = 0.85f)
                }
            )
            .border(2.dp, if (focused) Color.White else Color.Transparent, shape)
            .combinedClickable(onClick = onClick, onLongClick = onLongClick)
    ) { content(focused) }
}

@Composable
private fun TvButton(
    text: String,
    modifier: Modifier = Modifier,
    focusRequester: FocusRequester? = null,
    centerText: Boolean = false,
    onClick: () -> Unit,
) {
    Focusable(modifier, focusRequester = focusRequester, onClick = onClick) { focused ->
        Text(
            text,
            (if (centerText) Modifier.fillMaxWidth() else Modifier).padding(horizontal = 26.dp, vertical = 13.dp),
            textAlign = if (centerText) androidx.compose.ui.text.style.TextAlign.Center else null,
            color = if (focused) Color.Black else Color.White,
            fontWeight = FontWeight.Bold,
            fontSize = 17.sp,
            maxLines = 1
        )
    }
}

private fun clock(ms: Long): String {
    val s = ms / 1000
    return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s % 3600 / 60, s % 60) else "%d:%02d".format(s / 60, s % 60)
}

private fun play(context: Context, items: List<Item>, index: Int) {
    PlayQueue.start(context, items.map { Entry(it.name, it.url.orEmpty(), it.logo, it.kind) }, index)
}

/** Capa/logo com selo de assistido, favorito e barra de progresso. */
@Composable
private fun PosterCard(item: Item, width: Dp, onClick: () -> Unit, onLong: () -> Unit) {
    val watch = Store.get(item.key)
    val fav = Store.isFavorite(item)
    val live = item.kind == Kind.LIVE
    Focusable(Modifier.width(width), onClick = onClick, onLongClick = onLong) { f ->
        Column {
            Box(Modifier.fillMaxWidth().aspectRatio(if (live) 1.6f else 2f / 3f).background(Color(0xFF1C1C34))) {
                AsyncImage(
                    item.logo, null, Modifier.fillMaxSize().padding(if (live) 14.dp else 0.dp),
                    contentScale = if (live) ContentScale.Fit else ContentScale.Crop
                )
                if (watch?.watched == true) {
                    Text(
                        "✓ Assistido", Modifier.align(Alignment.TopStart).padding(6.dp)
                            .clip(RoundedCornerShape(6.dp)).background(Color(0xCC1B8F4A)).padding(horizontal = 8.dp, vertical = 3.dp),
                        color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.Bold
                    )
                }
                if (fav) {
                    Text(
                        "★", Modifier.align(Alignment.TopEnd).padding(6.dp)
                            .clip(RoundedCornerShape(6.dp)).background(Color(0xCC000000)).padding(horizontal = 8.dp, vertical = 2.dp),
                        color = Gold, fontSize = 16.sp
                    )
                }
                if (watch != null && watch.resumable) {
                    Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(5.dp).background(Color(0x66FFFFFF))) {
                        Box(Modifier.fillMaxWidth(watch.fraction).fillMaxHeight().background(Gold))
                    }
                }
            }
            Text(
                item.name, Modifier.padding(8.dp), maxLines = 2, overflow = TextOverflow.Ellipsis,
                color = if (f) Color.Black else Color.White, fontSize = 14.sp, minLines = 2
            )
        }
    }
}

/** Menu de opções (segurar OK): favoritar e marcar como assistido. */
@Composable
private fun OptionsDialog(item: Item, onDismiss: () -> Unit) {
    val first = remember { FocusRequester() }
    val canWatch = item.kind != Kind.LIVE && item.url != null
    Dialog(onDismissRequest = onDismiss) {
        Column(
            Modifier.clip(RoundedCornerShape(20.dp)).background(Color(0xFF1B1840)).padding(28.dp).width(420.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text(item.name, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            TvButton(
                if (Store.isFavorite(item)) "★  Remover dos favoritos" else "☆  Adicionar aos favoritos",
                Modifier.fillMaxWidth(), focusRequester = first
            ) { Store.toggleFavorite(item); onDismiss() }
            if (canWatch) {
                val watched = Store.isWatched(item.key)
                TvButton(
                    if (watched) "Marcar como não assistido" else "Marcar como assistido", Modifier.fillMaxWidth()
                ) { Store.setWatched(item.key, item.name, item.logo, item.kind, !watched); onDismiss() }
            }
            TvButton("Fechar", Modifier.fillMaxWidth(), onClick = onDismiss)
        }
    }
    LaunchedEffect(Unit) { runCatching { first.requestFocus() } }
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
        Modifier.fillMaxSize().padding(horizontal = 80.dp, vertical = 40.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(Modifier.weight(0.8f), contentAlignment = Alignment.Center) { Logo(360.dp) }
        Spacer(Modifier.width(40.dp))
        Column(Modifier.weight(1.2f), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(
                title, fontSize = 34.sp, lineHeight = 40.sp, fontWeight = FontWeight.Black, color = Color.White,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center
            )
            Spacer(Modifier.height(10.dp))
            Text(hint, fontSize = 19.sp, color = Muted, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            Spacer(Modifier.height(30.dp))
            Column(
                Modifier.clip(RoundedCornerShape(18.dp)).background(Color(0x992A1B5E))
                    .border(1.5.dp, Gold.copy(alpha = 0.7f), RoundedCornerShape(18.dp))
                    .padding(horizontal = 36.dp, vertical = 24.dp)
            ) {
                Text("MAC DO APARELHO", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = Gold, letterSpacing = 3.sp)
                Spacer(Modifier.height(6.dp))
                Text(
                    mac, fontSize = 36.sp, maxLines = 1, softWrap = false,
                    fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, color = Color.White
                )
            }
            Spacer(Modifier.height(30.dp))
            TvButton(if (checking) "Verificando..." else "Verificar ativação", focusRequester = focus, onClick = onRetry)
            Spacer(Modifier.height(14.dp))
            Box(Modifier.height(28.dp), contentAlignment = Alignment.Center) {
                if (checking) CircularProgressIndicator(Modifier.size(24.dp), color = Gold, strokeWidth = 3.dp)
            }
            Spacer(Modifier.height(4.dp))
            Text(
                "A tela é liberada automaticamente após a ativação.", fontSize = 14.sp, color = Muted,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center
            )
        }
    }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
}

// ---------------------------------------------------------------- Login da lista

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
        runCatching { first.requestFocus() }
    }

    val fieldShape = RoundedCornerShape(14.dp)
    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedBorderColor = Gold, unfocusedBorderColor = Color(0x669C9CB8),
        focusedTextColor = Color.White, unfocusedTextColor = Color.White,
        focusedLabelColor = Gold, unfocusedLabelColor = Muted, cursorColor = Gold,
        focusedContainerColor = Color(0x33000000), unfocusedContainerColor = Color(0x33000000)
    )
    val centered = androidx.compose.ui.text.style.TextAlign.Center

    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(
            Modifier.width(540.dp)
                .verticalScroll(rememberScrollState())
                .clip(RoundedCornerShape(26.dp))
                .background(Color(0xB30F0D2B))
                .border(1.dp, Gold.copy(alpha = 0.35f), RoundedCornerShape(26.dp))
                .padding(horizontal = 44.dp, vertical = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Logo(104.dp)
            Text("Bem-vindo", fontSize = 28.sp, fontWeight = FontWeight.Black, color = Color.White)
            Text("Entre com o seu acesso", fontSize = 15.sp, color = Muted, textAlign = centered)
            Spacer(Modifier.height(20.dp))

            val list = services
            when {
                list == null -> Row(Modifier.height(56.dp), verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(Modifier.size(22.dp), color = Gold, strokeWidth = 3.dp)
                    Spacer(Modifier.width(12.dp))
                    Text("Carregando serviços...", color = Muted, fontSize = 16.sp)
                }
                list.isEmpty() -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        "Nenhum serviço disponível no momento.\nTente novamente ou fale com o seu revendedor.",
                        color = Muted, fontSize = 16.sp, textAlign = centered
                    )
                    Spacer(Modifier.height(14.dp))
                    TvButton("Tentar novamente", focusRequester = first) { reload++ }
                }
                else -> Focusable(Modifier.fillMaxWidth().height(58.dp), focusRequester = first, onClick = { pickerOpen = true }) { f ->
                    Row(Modifier.fillMaxSize().padding(horizontal = 18.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("Serviço", fontSize = 12.sp, color = if (f) Color(0xFF3A3000) else Muted)
                            Text(
                                selected?.name ?: "Selecione o serviço", maxLines = 1, overflow = TextOverflow.Ellipsis,
                                fontSize = 18.sp, fontWeight = FontWeight.Bold,
                                color = if (f) Color.Black else if (selected == null) Muted else Color.White
                            )
                        }
                        Text("▾", fontSize = 22.sp, color = if (f) Color.Black else Gold)
                    }
                }
            }

            if (!list.isNullOrEmpty()) {
                Spacer(Modifier.height(12.dp))
                OutlinedTextField(
                    user, { user = it.trim() }, Modifier.fillMaxWidth(), singleLine = true, shape = fieldShape,
                    label = { Text("Usuário") }, colors = fieldColors
                )
                Spacer(Modifier.height(10.dp))
                OutlinedTextField(
                    pass, { pass = it.trim() }, Modifier.fillMaxWidth(), singleLine = true, shape = fieldShape,
                    label = { Text("Senha") }, colors = fieldColors,
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password)
                )
                val shown = formError ?: error
                if (shown != null) {
                    Spacer(Modifier.height(10.dp))
                    Text(shown, color = Danger, fontSize = 15.sp, textAlign = centered)
                }
                Spacer(Modifier.height(18.dp))
                TvButton("Entrar", Modifier.fillMaxWidth(), centerText = true) {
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
                Spacer(Modifier.height(10.dp))
                TvButton("Voltar", Modifier.fillMaxWidth(), centerText = true, onClick = onBack)
            }
        }
    }

    if (pickerOpen) {
        val pick = remember { FocusRequester() }
        Dialog(onDismissRequest = { pickerOpen = false }) {
            Column(
                Modifier.clip(RoundedCornerShape(22.dp)).background(Color(0xFF1B1840))
                    .padding(26.dp).width(440.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text("Escolha o serviço", color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold)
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
    LaunchedEffect(Unit) { runCatching { first.requestFocus() } }
}

// ---------------------------------------------------------------- Navegação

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
    val tabs = listOf("Início", "TV ao Vivo", "Filmes", "Séries", "Buscar", "Conta")
    var tab by remember { mutableIntStateOf(0) }
    var category by remember { mutableIntStateOf(0) }
    var openSeries by remember { mutableStateOf<Item?>(null) }
    var openMovie by remember { mutableStateOf<Item?>(null) }
    var menuItem by remember { mutableStateOf<Item?>(null) }
    val firstTab = remember { FocusRequester() }

    openSeries?.let { EpisodesScreen(it, library, source) { openSeries = null }; return }
    openMovie?.let { MovieScreen(it) { openMovie = null }; return }

    fun open(item: Item, queue: List<Item> = listOf(item), index: Int = 0, direct: Boolean = false) {
        when {
            item.kind == Kind.SERIES -> openSeries = item
            item.kind == Kind.MOVIE && !direct -> openMovie = item
            else -> play(context, queue, index)
        }
    }

    Column(Modifier.fillMaxSize().padding(horizontal = 40.dp, vertical = 22.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Logo(60.dp)
            Spacer(Modifier.width(22.dp))
            tabs.forEachIndexed { i, name ->
                Focusable(
                    Modifier.padding(end = 10.dp), selected = tab == i,
                    focusRequester = if (i == 0) firstTab else null,
                    onClick = { tab = i; category = 0 }
                ) { focused ->
                    Text(
                        name, Modifier.padding(horizontal = 20.dp, vertical = 10.dp),
                        color = if (focused) Color.Black else if (tab == i) Gold else Color.White,
                        fontWeight = FontWeight.Bold, fontSize = 17.sp, maxLines = 1
                    )
                }
            }
        }
        Spacer(Modifier.height(14.dp))

        when (tab) {
            0 -> HomeTab(library, ::open) { menuItem = it }
            1, 2, 3 -> CategoryTab(tab, library, ::open) { menuItem = it }
            4 -> SearchTab(library, ::open) { menuItem = it }
            else -> AccountPanel(mac, activation, source, onChangeList, onReload)
        }
    }
    menuItem?.let { OptionsDialog(it) { menuItem = null } }
    LaunchedEffect(Unit) { runCatching { firstTab.requestFocus() } }
}

@Composable
private fun Section(title: String, items: List<Item>, onOpen: (Item, List<Item>, Int) -> Unit, onMenu: (Item) -> Unit) {
    if (items.isEmpty()) return
    Text(title, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(bottom = 8.dp))
    LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp), contentPadding = PaddingValues(end = 24.dp, bottom = 4.dp)) {
        itemsIndexed(items, key = { i, it -> "${it.key}#$i" }) { i, item ->
            PosterCard(item, if (item.kind == Kind.LIVE) 210.dp else 140.dp, { onOpen(item, items, i) }, { onMenu(item) })
        }
    }
    Spacer(Modifier.height(18.dp))
}

@Composable
private fun HomeTab(
    library: Library,
    onOpen: (item: Item, queue: List<Item>, index: Int, direct: Boolean) -> Unit,
    onMenu: (Item) -> Unit,
) {
    val continueItems = Store.continueWatching().map { Item(it.key, it.title, it.logo, it.key, it.kind) }
    val favorites = Store.favorites.toList()
    val movies = remember(library) { library.movies.flatMap { it.items }.take(40) }
    val series = remember(library) { library.series.flatMap { it.items }.take(40) }
    val live = remember(library) { library.live.flatMap { it.items }.take(40) }

    LazyColumn(Modifier.fillMaxSize()) {
        item {
            Section("Continuar assistindo", continueItems, { it, q, i -> onOpen(it, q, i, true) }, onMenu)
            Section("Meus favoritos", favorites, { it, q, i -> onOpen(it, q, i, false) }, onMenu)
            Section("Filmes", movies, { it, q, i -> onOpen(it, q, i, false) }, onMenu)
            Section("Séries", series, { it, q, i -> onOpen(it, q, i, false) }, onMenu)
            Section("Canais", live, { it, q, i -> onOpen(it, q, i, false) }, onMenu)
            if (continueItems.isEmpty() && favorites.isEmpty() && movies.isEmpty() && series.isEmpty() && live.isEmpty()) {
                Text("Sua lista não trouxe conteúdo.", color = Muted, fontSize = 20.sp)
            }
            Text("Dica: segure o botão OK sobre um item para favoritar ou marcar como assistido.", color = Muted, fontSize = 13.sp)
        }
    }
}

@Composable
private fun CategoryTab(
    tab: Int,
    library: Library,
    onOpen: (item: Item, queue: List<Item>, index: Int, direct: Boolean) -> Unit,
    onMenu: (Item) -> Unit,
) {
    var category by remember(tab) { mutableIntStateOf(0) }
    val categories = when (tab) {
        1 -> library.live
        2 -> library.movies
        else -> library.series
    }
    if (categories.isEmpty()) {
        Centered { Text("Nada nesta seção da sua lista.", color = Muted, fontSize = 20.sp) }
        return
    }
    val safe = category.coerceIn(0, categories.lastIndex)
    val items = categories[safe].items

    Row(Modifier.fillMaxSize()) {
        LazyColumn(Modifier.width(290.dp).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            itemsIndexed(categories, key = { i, c -> "$tab-$i-${c.name}" }) { i, c ->
                Focusable(Modifier.fillMaxWidth(), selected = i == safe, onClick = { category = i }) { f ->
                    Row(Modifier.padding(horizontal = 16.dp, vertical = 12.dp)) {
                        Text(
                            c.name, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis,
                            color = if (f) Color.Black else Color.White, fontSize = 16.sp
                        )
                        Text("${c.items.size}", color = if (f) Color.Black else Muted, fontSize = 14.sp)
                    }
                }
            }
        }
        Spacer(Modifier.width(20.dp))
        if (tab == 1) {
            LazyColumn(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                itemsIndexed(items, key = { i, it -> "${it.id}#$i" }) { i, item ->
                    Focusable(Modifier.fillMaxWidth(), onClick = { onOpen(item, items, i, false) }, onLongClick = { onMenu(item) }) { f ->
                        Row(Modifier.padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
                            AsyncImage(item.logo, null, Modifier.size(width = 72.dp, height = 44.dp), contentScale = ContentScale.Fit)
                            Spacer(Modifier.width(16.dp))
                            Text(
                                item.name, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis,
                                color = if (f) Color.Black else Color.White, fontSize = 18.sp
                            )
                            if (Store.isFavorite(item)) Text("★", color = if (f) Color.Black else Gold, fontSize = 20.sp)
                        }
                    }
                }
            }
        } else {
            LazyVerticalGrid(
                GridCells.Adaptive(140.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(4.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                itemsIndexed(items, key = { i, it -> "${it.id}#$i" }) { i, item ->
                    PosterCard(item, 140.dp, { onOpen(item, items, i, false) }, { onMenu(item) })
                }
            }
        }
    }
}

@Composable
private fun SearchTab(
    library: Library,
    onOpen: (item: Item, queue: List<Item>, index: Int, direct: Boolean) -> Unit,
    onMenu: (Item) -> Unit,
) {
    var query by remember { mutableStateOf("") }
    val all = remember(library) { library.live.flatMap { it.items } + library.movies.flatMap { it.items } + library.series.flatMap { it.items } }
    val results = remember(query, all) {
        if (query.trim().length < 2) emptyList() else all.filter { it.name.contains(query.trim(), ignoreCase = true) }.take(150)
    }
    OutlinedTextField(
        query, { query = it }, Modifier.fillMaxWidth(), singleLine = true,
        label = { Text("Buscar canais, filmes e séries") },
        colors = OutlinedTextFieldDefaults.colors(
            focusedBorderColor = Gold, unfocusedBorderColor = Muted,
            focusedTextColor = Color.White, unfocusedTextColor = Color.White,
            focusedLabelColor = Gold, unfocusedLabelColor = Muted, cursorColor = Gold
        )
    )
    Spacer(Modifier.height(12.dp))
    when {
        query.trim().length < 2 -> Text("Digite ao menos 2 letras.", color = Muted, fontSize = 16.sp)
        results.isEmpty() -> Text("Nada encontrado para \"${query.trim()}\".", color = Muted, fontSize = 18.sp)
        else -> LazyVerticalGrid(
            GridCells.Adaptive(140.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(4.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            itemsIndexed(results, key = { i, it -> "${it.id}#$i" }) { i, item ->
                PosterCard(item, 140.dp, { onOpen(item, listOf(item), 0, false) }, { onMenu(item) })
            }
        }
    }
}

@Composable
private fun AccountPanel(mac: String, activation: Activation?, source: Source, onChangeList: () -> Unit, onReload: () -> Unit) {
    Column(Modifier.padding(24.dp)) {
        Text("MAC do aparelho", color = Muted, fontSize = 15.sp)
        Text(mac, color = Color.White, fontSize = 30.sp, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(16.dp))
        Text("Assinatura válida até", color = Muted, fontSize = 15.sp)
        Text(formatDate(activation?.expiresAt), color = Gold, fontSize = 26.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(16.dp))
        Text("Lista atual", color = Muted, fontSize = 15.sp)
        Text(
            when {
                source.isXtream -> (source.service.ifBlank { "Servidor" }) + "  ·  " + source.user
                else -> "Lista M3U"
            },
            color = Color.White, fontSize = 20.sp, maxLines = 1, overflow = TextOverflow.Ellipsis
        )
        Spacer(Modifier.height(26.dp))
        Row {
            TvButton("Trocar lista", onClick = onChangeList)
            Spacer(Modifier.width(16.dp))
            TvButton("Recarregar lista", onClick = onReload)
        }
        Spacer(Modifier.height(20.dp))
        Text("King TV ${BuildConfig.VERSION_NAME}", color = Muted, fontSize = 14.sp)
    }
}

// ---------------------------------------------------------------- Filme

@Composable
private fun MovieScreen(movie: Item, onBack: () -> Unit) {
    val context = LocalContext.current
    val first = remember { FocusRequester() }
    BackHandler(onBack = onBack)
    val watch = Store.get(movie.key)
    val watched = watch?.watched == true
    val resumable = watch?.resumable == true

    Row(Modifier.fillMaxSize().padding(horizontal = 80.dp, vertical = 40.dp), verticalAlignment = Alignment.CenterVertically) {
        AsyncImage(
            movie.logo, null,
            Modifier.width(260.dp).aspectRatio(2f / 3f).clip(RoundedCornerShape(14.dp)).background(Panel),
            contentScale = ContentScale.Crop
        )
        Spacer(Modifier.width(40.dp))
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(movie.name, color = Color.White, fontSize = 32.sp, fontWeight = FontWeight.Black, maxLines = 3, overflow = TextOverflow.Ellipsis)
            Text(
                when {
                    watched -> "✓ Assistido"
                    resumable -> "Parou em ${clock(watch!!.position)} de ${clock(watch.duration)}"
                    else -> "Filme"
                },
                color = if (watched) Color(0xFF4CD18A) else Muted, fontSize = 18.sp
            )
            Spacer(Modifier.height(6.dp))
            if (resumable) {
                TvButton("▶  Continuar de ${clock(watch!!.position)}", focusRequester = first) { play(context, listOf(movie), 0) }
                TvButton("↺  Assistir do início") {
                    Store.setWatched(movie.key, movie.name, movie.logo, movie.kind, false)
                    play(context, listOf(movie), 0)
                }
            } else {
                TvButton(if (watched) "▶  Assistir novamente" else "▶  Assistir", focusRequester = first) { play(context, listOf(movie), 0) }
            }
            TvButton(if (watched) "Marcar como não assistido" else "Marcar como assistido") {
                Store.setWatched(movie.key, movie.name, movie.logo, movie.kind, !watched)
            }
            TvButton(if (Store.isFavorite(movie)) "★  Remover dos favoritos" else "☆  Adicionar aos favoritos") {
                Store.toggleFavorite(movie)
            }
            TvButton("Voltar", onClick = onBack)
        }
    }
    LaunchedEffect(Unit) { runCatching { first.requestFocus() } }
}

// ---------------------------------------------------------------- Série

@Composable
private fun EpisodesScreen(series: Item, library: Library, source: Source, onBack: () -> Unit) {
    val context = LocalContext.current
    var episodes by remember { mutableStateOf<List<Episode>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    val firstButton = remember { FocusRequester() }
    val listFocus = remember { FocusRequester() }
    val listState = rememberLazyListState()
    BackHandler(onBack = onBack)

    LaunchedEffect(series.id) {
        try {
            episodes = withContext(Dispatchers.IO) { loadEpisodes(source, library, series) }
        } catch (e: Exception) {
            error = friendly(e)
        }
    }

    val list = episodes
    fun label(ep: Episode) = "${series.name} · T${ep.season} E${ep.number}"
    val nextIndex = list?.indexOfFirst { !Store.isWatched(it.url) }?.takeIf { it >= 0 }
    val allWatched = list != null && list.isNotEmpty() && list.all { Store.isWatched(it.url) }

    Row(Modifier.fillMaxSize().padding(horizontal = 48.dp, vertical = 32.dp)) {
        Column(Modifier.width(250.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            AsyncImage(
                series.logo, null,
                Modifier.fillMaxWidth().aspectRatio(2f / 3f).clip(RoundedCornerShape(12.dp)).background(Panel),
                contentScale = ContentScale.Crop
            )
            Text(series.name, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (list != null && list.isNotEmpty()) {
                val idx = nextIndex ?: 0
                TvButton(
                    if (allWatched) "▶  Rever do início" else "▶  Continuar T${list[idx].season} E${list[idx].number}",
                    Modifier.fillMaxWidth(), focusRequester = firstButton
                ) { PlayQueue.start(context, list.map { Entry(label(it), it.url, series.logo, Kind.SERIES) }, idx) }
                TvButton(
                    if (allWatched) "Desmarcar todos" else "Marcar todos como assistidos", Modifier.fillMaxWidth()
                ) { list.forEach { Store.setWatched(it.url, label(it), series.logo, Kind.SERIES, !allWatched) } }
            }
            TvButton(if (Store.isFavorite(series)) "★  Favorita" else "☆  Favoritar", Modifier.fillMaxWidth()) {
                Store.toggleFavorite(series)
            }
        }
        Spacer(Modifier.width(32.dp))
        when {
            error != null -> Text(error!!, color = Danger, fontSize = 18.sp)
            list == null -> CircularProgressIndicator(color = Gold)
            list.isEmpty() -> Text("Nenhum episódio encontrado.", color = Muted, fontSize = 18.sp)
            else -> {
                LazyColumn(state = listState, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    itemsIndexed(list, key = { _, ep -> ep.url }) { i, ep ->
                        val w = Store.get(ep.url)
                        Focusable(
                            Modifier.fillMaxWidth(),
                            focusRequester = if (i == (nextIndex ?: 0)) listFocus else null,
                            onLongClick = {
                                Store.setWatched(ep.url, label(ep), series.logo, Kind.SERIES, !(w?.watched == true))
                            },
                            onClick = {
                                PlayQueue.start(context, list.map { Entry(label(it), it.url, series.logo, Kind.SERIES) }, i)
                            }
                        ) { f ->
                            Row(Modifier.padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                                Text(
                                    "T${ep.season} E${ep.number}", Modifier.width(92.dp),
                                    color = if (f) Color.Black else Gold, fontWeight = FontWeight.Bold, fontSize = 17.sp
                                )
                                Text(
                                    ep.title, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis,
                                    color = if (f) Color.Black else Color.White, fontSize = 17.sp
                                )
                                when {
                                    w?.watched == true -> Text("✓ Assistido", color = if (f) Color(0xFF0B5A2E) else Color(0xFF4CD18A), fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                    w?.resumable == true -> Text("${(w.fraction * 100).toInt()}%  ·  ${clock(w.position)}", color = if (f) Color.Black else Muted, fontSize = 15.sp)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    LaunchedEffect(list) {
        if (!list.isNullOrEmpty()) {
            listState.scrollToItem(nextIndex ?: 0)
            runCatching { listFocus.requestFocus() }
        }
    }
}
