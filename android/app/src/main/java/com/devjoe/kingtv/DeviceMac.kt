package com.devjoe.kingtv

import android.annotation.SuppressLint
import android.content.Context
import android.provider.Settings
import java.io.File
import java.net.NetworkInterface
import java.security.MessageDigest

/**
 * MAC usado na ativação.
 *
 * 1. MAC real da placa cabeada (eth0) ou Wi-Fi (wlan0) — funciona na maioria dos TV Box.
 * 2. Se o Android esconder o MAC (Android 11+ em algumas TVs), gera um MAC fixo a partir
 *    do ANDROID_ID do aparelho, que sobrevive a reinstalações do mesmo APK.
 *
 * O valor é gravado na primeira execução para não mudar quando a TV troca de Wi-Fi para cabo.
 */
object DeviceMac {
    private const val PREFS = "king_tv_device"
    private const val KEY = "device_mac"
    private val INVALID = setOf("000000000000", "020000000000", "FFFFFFFFFFFF")

    fun get(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        prefs.getString(KEY, null)?.let { return it }
        val mac = hardwareMac() ?: derivedMac(context)
        prefs.edit().putString(KEY, mac).apply()
        return mac
    }

    private fun hardwareMac(): String? {
        for (name in listOf("eth0", "wlan0")) {
            fromSysFs(name)?.let { return it }
            fromInterface(name)?.let { return it }
        }
        return try {
            NetworkInterface.getNetworkInterfaces()?.toList()
                ?.filter { !it.isLoopback && !it.isVirtual }
                ?.firstNotNullOfOrNull { format(it.hardwareAddress) }
        } catch (_: Exception) {
            null
        }
    }

    private fun fromSysFs(name: String): String? = try {
        val file = File("/sys/class/net/$name/address")
        if (file.canRead()) clean(file.readText()) else null
    } catch (_: Exception) {
        null
    }

    private fun fromInterface(name: String): String? = try {
        format(NetworkInterface.getByName(name)?.hardwareAddress)
    } catch (_: Exception) {
        null
    }

    private fun format(bytes: ByteArray?): String? {
        if (bytes == null || bytes.size != 6) return null
        return clean(bytes.joinToString("") { "%02X".format(it) })
    }

    private fun clean(raw: String): String? {
        val hex = raw.uppercase().filter { it in "0123456789ABCDEF" }
        if (hex.length != 12 || hex in INVALID) return null
        return hex.chunked(2).joinToString(":")
    }

    @SuppressLint("HardwareIds")
    private fun derivedMac(context: Context): String {
        val androidId = Settings.Secure.getString(context.contentResolver, Settings.Secure.ANDROID_ID)
            ?: java.util.UUID.randomUUID().toString()
        val digest = MessageDigest.getInstance("SHA-256").digest("kingtv:$androidId".toByteArray())
        val bytes = digest.copyOf(6)
        // Bit "localmente administrado" ligado e unicast: não colide com MAC de fábrica.
        bytes[0] = ((bytes[0].toInt() and 0xFC) or 0x02).toByte()
        return bytes.joinToString(":") { "%02X".format(it) }
    }
}
