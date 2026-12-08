package com.freedomsimulator.android.bridge

import android.annotation.SuppressLint
import com.freedomsimulator.android.AppConfig
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager
import okhttp3.HttpUrl
import okhttp3.OkHttpClient

/** Native HTTP for the bridge: OkHttp is outside the WebView, so CORS doesn't apply (URLSession on iOS). */
internal object HttpClients {
    private val default: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(30, TimeUnit.SECONDS)
            .readTimeout(60, TimeUnit.SECONDS)
            .build()
    }

    private val localhost: OkHttpClient by lazy { localhostClient() }

    fun forUrl(url: HttpUrl): OkHttpClient = if (AppConfig.isLocalHost(url.host)) localhost else default

    // Accepts any certificate, but the client is only ever used for local dev hosts and its
    // hostname verifier rejects everything else: a self-signed https://localhost server works.
    @SuppressLint("CustomX509TrustManager", "TrustAllX509TrustManager")
    private fun localhostClient(): OkHttpClient {
        val trustAll = object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) = Unit
            override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) = Unit
            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
        }
        val ssl = SSLContext.getInstance("TLS").apply {
            init(null, arrayOf<TrustManager>(trustAll), SecureRandom())
        }
        return default.newBuilder()
            .sslSocketFactory(ssl.socketFactory, trustAll)
            .hostnameVerifier { hostname, _ -> AppConfig.isLocalHost(hostname) }
            .build()
    }
}
