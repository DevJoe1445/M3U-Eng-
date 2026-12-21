package com.devjoe.kingtv

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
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
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import kotlinx.coroutines.delay

/** Cadeado dourado usado nos canais bloqueados. */
@Composable
fun LockBadge(modifier: Modifier = Modifier, size: Dp = 16.dp) {
    Image(painterResource(R.drawable.ic_lock), null, modifier.size(size), colorFilter = ColorFilter.tint(Gold))
}

private const val PIN_LENGTH = 4

/** Teclado numérico para controle remoto: 4 dígitos, também aceita as teclas numéricas do controle. */
@Composable
private fun PinPad(title: String, subtitle: String, error: String?, onComplete: (String) -> Unit, onDismiss: () -> Unit) {
    var digits by remember { mutableStateOf("") }
    val firstKey = remember { FocusRequester() }

    LaunchedEffect(digits) {
        if (digits.length == PIN_LENGTH) {
            val typed = digits
            delay(140)
            onComplete(typed)
            digits = ""
        }
    }
    LaunchedEffect(Unit) { delay(80); runCatching { firstKey.requestFocus() } }

    fun press(d: String) { if (digits.length < PIN_LENGTH) digits += d }

    Dialog(onDismissRequest = onDismiss) {
        Column(
            Modifier.width(300.dp).clip(RoundedCornerShape(22.dp)).background(CardColor)
                .border(1.dp, Color(0x22FFFFFF), RoundedCornerShape(22.dp))
                .onPreviewKeyEvent { e ->
                    val code = e.nativeKeyEvent.keyCode
                    if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (code) {
                        in android.view.KeyEvent.KEYCODE_0..android.view.KeyEvent.KEYCODE_9 -> {
                            press((code - android.view.KeyEvent.KEYCODE_0).toString()); true
                        }
                        android.view.KeyEvent.KEYCODE_DEL -> { digits = digits.dropLast(1); true }
                        else -> false
                    }
                }
                .padding(horizontal = 24.dp, vertical = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            LockBadge(size = 26.dp)
            Spacer(Modifier.height(6.dp))
            Text(title, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            Text(
                error ?: subtitle, color = if (error != null) Danger else Dim, fontSize = 12.sp,
                textAlign = TextAlign.Center, modifier = Modifier.padding(top = 2.dp, bottom = 12.dp)
            )
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                repeat(PIN_LENGTH) { i ->
                    Box(
                        Modifier.size(14.dp).clip(CircleShape)
                            .background(if (i < digits.length) Gold else Color(0x33FFFFFF))
                    )
                }
            }
            Spacer(Modifier.height(14.dp))
            val rows = listOf(listOf("1", "2", "3"), listOf("4", "5", "6"), listOf("7", "8", "9"))
            Column(verticalArrangement = Arrangement.spacedBy(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                rows.forEachIndexed { r, row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        row.forEachIndexed { c, d ->
                            Key(d, if (r == 0 && c == 0) firstKey else null) { press(d) }
                        }
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Key("Apagar", null, small = true) { digits = digits.dropLast(1) }
                    Key("0", null) { press("0") }
                    Key("Fechar", null, small = true, onClick = onDismiss)
                }
            }
        }
    }
}

@Composable
private fun Key(label: String, focus: FocusRequester?, small: Boolean = false, onClick: () -> Unit) {
    Focusable(Modifier.size(width = 70.dp, height = 46.dp), corner = 12.dp, grow = 1.05f, focusRequester = focus, onClick = onClick) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Text(label, color = Color.White, fontSize = if (small) 12.sp else 20.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

/** Pede a senha; chama [onOk] se estiver certa. */
@Composable
fun VerifyPinDialog(title: String = "Digite a senha", onOk: () -> Unit, onDismiss: () -> Unit) {
    var error by remember { mutableStateOf<String?>(null) }
    PinPad(title, "Controle parental", error, onComplete = {
        if (Store.checkPin(it)) onOk() else error = "Senha incorreta. Tente novamente."
    }, onDismiss = onDismiss)
}

/** Cria uma nova senha (digitar duas vezes). Quando [forced], explica que a senha padrão precisa ser trocada. */
@Composable
fun ChangePinDialog(forced: Boolean, onDone: () -> Unit, onDismiss: () -> Unit) {
    var step by remember { mutableIntStateOf(0) }
    var first by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    PinPad(
        title = if (step == 0) "Crie uma nova senha" else "Confirme a nova senha",
        subtitle = if (step == 0) (if (forced) "Primeiro acesso: troque a senha padrão (0000)" else "Escolha 4 números") else "Digite novamente",
        error = error,
        onComplete = { typed ->
            error = null
            if (step == 0) {
                if (typed == "0000") error = "Escolha uma senha diferente de 0000."
                else { first = typed; step = 1 }
            } else if (typed == first) {
                Store.setPin(typed)
                onDone()
            } else {
                error = "As senhas não conferem. Recomece."
                step = 0
                first = ""
            }
        },
        onDismiss = onDismiss
    )
}
