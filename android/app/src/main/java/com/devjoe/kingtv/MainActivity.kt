package com.devjoe.kingtv

import android.content.Context
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val deviceId = deviceId(this)
        setContent {
            MaterialTheme {
                ActivationScreen(deviceId = deviceId)
            }
        }
    }

    private fun deviceId(context: Context): String {
        val preferences = context.getSharedPreferences("king_tv_device", Context.MODE_PRIVATE)
        val saved = preferences.getString("device_id", null)
        if (saved != null) return saved
        val generated = UUID.randomUUID().toString()
        preferences.edit().putString("device_id", generated).apply()
        return generated
    }
}

private data class ActivationState(val status: String, val expiresAt: String?)

@androidx.compose.runtime.Composable
private fun ActivationScreen(deviceId: String) {
    var state by remember { mutableStateOf<ActivationState?>(null) }
    var message by remember { mutableStateOf("Verificando autorização...") }
    var loading by remember { mutableStateOf(true) }
    val scope = rememberCoroutineScope()
    val focusRequester = remember { FocusRequester() }

    suspend fun refresh() {
        loading = true
        message = try {
            state = withContext(Dispatchers.IO) { SupabaseActivation.check(deviceId) }
            when {
                state?.status == "blocked" -> "Este aparelho foi bloqueado. Entre em contato com o administrador."
                state?.status != "active" -> "Envie o código do aparelho ao administrador para solicitar a ativação."
                !isValid(state?.expiresAt) -> "A licença expirou. Solicite a renovação ao administrador."
                else -> "Acesso autorizado até ${state?.expiresAt}."
            }
        } catch (error: Exception) {
            error.message ?: "Não foi possível verificar a ativação."
        }
        loading = false
    }

    LaunchedEffect(deviceId) { refresh() }

    Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Row(
            modifier = Modifier.fillMaxSize().padding(horizontal = 64.dp, vertical = 42.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(
                modifier = Modifier.weight(1f).padding(end = 48.dp),
                verticalArrangement = Arrangement.Center
            ) {
                Text("KING TV", fontSize = 42.sp, fontWeight = FontWeight.Black)
                Spacer(Modifier.height(18.dp))
                Text(message, fontSize = 20.sp)
                Spacer(Modifier.height(28.dp))
                Text("CÓDIGO DO APARELHO", fontSize = 13.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(8.dp))
                Text(deviceId, fontSize = 18.sp, fontFamily = FontFamily.Monospace)
                Spacer(Modifier.height(14.dp))
                Text(
                    "Este código identifica esta instalação. Ele não é o MAC físico da TV.",
                    fontSize = 13.sp
                )
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                if (loading) {
                    CircularProgressIndicator()
                }
                Spacer(Modifier.height(18.dp))
                Button(
                    modifier = Modifier.width(190.dp).focusRequester(focusRequester),
                    enabled = !loading,
                    onClick = { scope.launch { refresh() } }
                ) {
                    Text("Verificar novamente")
                }
            }
        }
    }

    LaunchedEffect(Unit) {
        focusRequester.requestFocus()
    }
}

private fun isValid(expiresAt: String?): Boolean {
    if (expiresAt == null) return false
    return try {
        val normalized = expiresAt
            .replace(Regex("\\.\\d+(?=[+-]|Z|$)"), "")
            .replace("Z", "+0000")
            .replace(Regex("([+-]\\d{2}):(\\d{2})$"), "$1$2")
        val formatter = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssZ", Locale.US).apply {
            isLenient = false
        }
        formatter.parse(normalized)?.after(Date()) == true
    } catch (_: Exception) {
        false
    }
}

private object SupabaseActivation {
    fun check(deviceId: String): ActivationState {
        val baseUrl = BuildConfig.SUPABASE_URL.trimEnd('/')
        val anonKey = BuildConfig.SUPABASE_ANON_KEY
        require(baseUrl.isNotBlank() && anonKey.isNotBlank()) {
            "O King TV ainda não foi conectado ao Supabase."
        }
        postRpc(baseUrl, anonKey, "register_device", JSONObject().put("p_device_id", deviceId))
        val result = postRpc(
            baseUrl,
            anonKey,
            "get_device_activation",
            JSONObject().put("p_device_id", deviceId)
        )
        val row = if (result is JSONArray) result.optJSONObject(0) else result as? JSONObject
        return ActivationState(
            status = row?.optString("status", "pending") ?: "pending",
            expiresAt = row?.optString("expires_at")?.takeIf { it.isNotBlank() && it != "null" }
        )
    }

    private fun postRpc(baseUrl: String, anonKey: String, function: String, body: JSONObject): Any {
        val connection = URL("$baseUrl/rest/v1/rpc/$function").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"
            connection.connectTimeout = 12_000
            connection.readTimeout = 12_000
            connection.doOutput = true
            connection.setRequestProperty("apikey", anonKey)
            connection.setRequestProperty("Authorization", "Bearer $anonKey")
            connection.setRequestProperty("Content-Type", "application/json")
            connection.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            val statusCode = connection.responseCode
            val stream = if (statusCode in 200..299) connection.inputStream else connection.errorStream
            val response = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            check(statusCode in 200..299) { "Supabase respondeu HTTP $statusCode: $response" }
            if (response.isBlank()) return JSONObject()
            return if (response.trimStart().startsWith("[")) JSONArray(response) else JSONObject(response)
        } finally {
            connection.disconnect()
        }
    }
}
