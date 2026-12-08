package com.freedomsimulator.android.auth

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.freedomsimulator.android.Prefs
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONObject

/**
 * The hermes account the simulator signs in with (FAIA-1865).
 *
 * `FreedomApp.authorize()` goes through native: it POSTs `{ login, password }` to hermes's
 * `/api/auth/login` and hands the returned token to the web app's Promise. hermes puts the
 * account's own IIN, phone and name in the token; the simulator never sends an identity.
 */
data class LoginCredentials(val login: String, val password: String) {
    val isComplete: Boolean
        get() = login.isNotBlank() && password.isNotEmpty()

    /** JSON body for POST /api/auth/login. */
    fun requestBody(): JSONObject = JSONObject()
        .put("login", login.trim())
        .put("password", password)

    // Keep the password out of logs and crash reports.
    override fun toString(): String = "LoginCredentials(login=$login, password=***)"

    companion object {
        val EMPTY = LoginCredentials("", "")
    }
}

/**
 * Login in SharedPreferences; password encrypted with an AES-GCM key that lives in the Android
 * Keystore and never leaves this device (the Keychain's ThisDeviceOnly on iOS). Neither reaches
 * the page or the console. allowBackup is off, so the ciphertext isn't restored elsewhere.
 */
class CredentialsStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(Prefs.FILE, Context.MODE_PRIVATE)

    var login: String
        get() = prefs.getString(Prefs.LOGIN, "").orEmpty()
        set(value) = prefs.edit().putString(Prefs.LOGIN, value).apply()

    fun load(): LoginCredentials = LoginCredentials(login, readPassword())

    fun readPassword(): String {
        val stored = prefs.getString(Prefs.PASSWORD_ENCRYPTED, null) ?: return ""
        return try {
            decrypt(stored)
        } catch (e: Exception) {
            // Key invalidated or data corrupted: behave as if no password was saved.
            ""
        }
    }

    /** Replaces the stored password; an empty one deletes it. */
    fun savePassword(password: String) {
        if (password.isEmpty()) {
            prefs.edit().remove(Prefs.PASSWORD_ENCRYPTED).apply()
            return
        }
        prefs.edit().putString(Prefs.PASSWORD_ENCRYPTED, encrypt(password)).apply()
    }

    private fun secretKey(): SecretKey {
        val keyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }

        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build()
        )
        return generator.generateKey()
    }

    private fun encrypt(plain: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val ciphertext = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        return encode(cipher.iv) + ":" + encode(ciphertext)
    }

    private fun decrypt(stored: String): String {
        val (iv, ciphertext) = stored.split(":", limit = 2).map { Base64.decode(it, Base64.NO_WRAP) }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, iv))
        return String(cipher.doFinal(ciphertext), Charsets.UTF_8)
    }

    private fun encode(bytes: ByteArray): String = Base64.encodeToString(bytes, Base64.NO_WRAP)

    private companion object {
        const val KEYSTORE = "AndroidKeyStore"
        const val KEY_ALIAS = "hermes-login-password"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
    }
}
