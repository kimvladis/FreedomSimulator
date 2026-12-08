@file:OptIn(ExperimentalMaterial3Api::class)

package com.freedomsimulator.android.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.webkit.CookieManager
import android.webkit.WebStorage
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import com.freedomsimulator.android.AppConfig
import com.freedomsimulator.android.Prefs
import com.freedomsimulator.android.auth.CredentialsStore
import com.freedomsimulator.android.auth.LoginCredentials
import com.freedomsimulator.android.console.Console
import com.freedomsimulator.android.console.ConsoleFilter
import com.freedomsimulator.android.console.LogType

private val THEMES = listOf("Light" to "light", "Dark" to "dark")
private val LANGUAGES = listOf("🇰🇿 KK" to "kk", "🇷🇺 RU" to "ru", "🇬🇧 EN" to "en")

/** Asked for on the main screen like PermissionsPrimer on iOS; contacts are asked for on first use. */
private val PRIMED_PERMISSIONS = arrayOf(
    Manifest.permission.ACCESS_FINE_LOCATION,
    Manifest.permission.ACCESS_COARSE_LOCATION,
    Manifest.permission.RECORD_AUDIO,
    Manifest.permission.CAMERA,
)

/**
 * The simulator's main screen, after MainSimulatorView.swift: account, appearance, console,
 * debug and reference config, with Launch pinned at the bottom.
 */
@Composable
fun MainScreen(onLaunch: (url: String, endpoint: String) -> Unit) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences(Prefs.FILE, Context.MODE_PRIVATE) }
    val credentialsStore = remember { CredentialsStore(context) }

    var themeIndex by remember { mutableIntStateOf(prefs.getInt(Prefs.THEME_INDEX, 0)) }
    var languageIndex by remember { mutableIntStateOf(prefs.getInt(Prefs.LANGUAGE_INDEX, 0)) }
    var login by remember { mutableStateOf(credentialsStore.login) }
    var password by remember { mutableStateOf(credentialsStore.readPassword()) }
    var didConfigure by rememberSaveable { mutableStateOf(false) }

    val credentials = LoginCredentials(login, password)
    val themeCode = THEMES[themeIndex.coerceIn(THEMES.indices)].second
    val languageCode = LANGUAGES[languageIndex.coerceIn(LANGUAGES.indices)].second
    val baseUrl = AppConfig.miniAppUrl
    val launchUrl = remember(baseUrl, themeCode, languageCode) { launchUrl(baseUrl, themeCode, languageCode) }
    val miniAppHost = Uri.parse(baseUrl).host ?: baseUrl

    val permissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { results ->
        results.forEach { (permission, granted) ->
            Console.log(
                "${permission.substringAfterLast('.')} permission ${if (granted) "granted" else "denied"}",
                if (granted) LogType.SUCCESS else LogType.WARNING,
            )
        }
    }

    LaunchedEffect(Unit) {
        if (didConfigure) return@LaunchedEffect
        didConfigure = true
        Console.log("🚀 Freedom WebView Simulator (Android) Ready", LogType.SUCCESS)
        Console.log("🔧 ${AppConfig.environmentName} · endpoint ${AppConfig.apiEndpoint}")
        if (!credentials.isComplete) {
            Console.log("ℹ️ Enter your hermes login and password under Account to launch", LogType.WARNING)
        }
        val missing = PRIMED_PERMISSIONS.filter {
            ContextCompat.checkSelfPermission(context, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isNotEmpty()) permissionLauncher.launch(missing.toTypedArray())
    }

    fun launch() {
        val url = launchUrl ?: run {
            Console.log("❌ Invalid URL: $baseUrl", LogType.ERROR)
            return
        }
        if (!credentials.isComplete) {
            Console.log("❌ Enter your hermes login and password under Account", LogType.ERROR)
            return
        }
        credentialsStore.savePassword(password)
        Console.log("🌐 Presenting fullscreen: $url")
        Console.log("🎨 Theme: $themeCode · 🌍 Language: $languageCode")
        Console.log("👤 Account: ${login.trim()}")
        onLaunch(url, AppConfig.apiEndpoint)
    }

    MaterialTheme(colorScheme = if (themeIndex == 1) darkColorScheme() else lightColorScheme()) {
        Scaffold(
            modifier = Modifier.imePadding(),
            topBar = { TopAppBar(title = { Text("Freedom Simulator") }) },
            bottomBar = {
                LaunchBar(
                    enabled = launchUrl != null && credentials.isComplete,
                    subtitle = "${login.trim().ifEmpty { "no account" }} · $miniAppHost · $themeCode · $languageCode",
                    onClick = { launch() },
                )
            },
        ) { padding ->
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp),
                verticalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                Spacer(Modifier.height(4.dp))

                Section("Target", footer = launchUrl ?: "Invalid URL") {
                    InfoRow("Mini app", miniAppHost)
                }

                AccountSection(
                    login = login,
                    password = password,
                    onLoginChange = {
                        login = it
                        credentialsStore.login = it
                    },
                    onPasswordChange = { password = it },
                    onPasswordDone = { credentialsStore.savePassword(password) },
                )

                Section("Appearance") {
                    Segmented(THEMES.map { it.first }, themeIndex) {
                        themeIndex = it
                        prefs.edit().putInt(Prefs.THEME_INDEX, it).apply()
                    }
                    Spacer(Modifier.height(8.dp))
                    Segmented(LANGUAGES.map { it.first }, languageIndex) {
                        languageIndex = it
                        prefs.edit().putInt(Prefs.LANGUAGE_INDEX, it).apply()
                    }
                }

                ConsoleSection()

                DebugSection()

                Section(
                    "Configuration",
                    footer = "Reference only. authorize() POSTs the account's login and password to hermes /api/auth/login.",
                ) {
                    InfoRow("Environment", AppConfig.environmentName)
                    InfoRow("Endpoint", Uri.parse(AppConfig.apiEndpoint).host ?: AppConfig.apiEndpoint)
                    InfoRow("Authorization", "hermes login")
                    InfoRow("Account", if (credentials.isComplete) login.trim() else "Missing")
                    InfoRow("Build", AppConfig.buildString)
                }

                Spacer(Modifier.height(8.dp))
            }
        }
    }
}

private fun launchUrl(base: String, theme: String, language: String): String? {
    val uri = Uri.parse(base)
    val scheme = uri.scheme?.lowercase()
    if ((scheme != "http" && scheme != "https") || uri.host.isNullOrEmpty()) return null
    return uri.buildUpon()
        .appendQueryParameter("theme", theme)
        .appendQueryParameter("language", language)
        .build()
        .toString()
}

// MARK: - Sections

@Composable
private fun AccountSection(
    login: String,
    password: String,
    onLoginChange: (String) -> Unit,
    onPasswordChange: (String) -> Unit,
    onPasswordDone: () -> Unit,
) {
    val focusManager = LocalFocusManager.current
    Section(
        "Account",
        footer = "authorize() signs this account in at hermes; the token carries the account's own IIN, " +
            "phone and name. The password is encrypted with a key in the Android Keystore.",
    ) {
        OutlinedTextField(
            value = login,
            onValueChange = onLoginChange,
            label = { Text("Login") },
            singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )
        Spacer(Modifier.height(8.dp))
        OutlinedTextField(
            value = password,
            onValueChange = onPasswordChange,
            label = { Text("Password") },
            singleLine = true,
            visualTransformation = PasswordVisualTransformation(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = {
                onPasswordDone()
                focusManager.clearFocus()
            }),
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

@Composable
private fun ConsoleSection() {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val entries by Console.entries.collectAsState()
    var filter by rememberSaveable { mutableStateOf(ConsoleFilter.ALL) }
    var autoScroll by rememberSaveable { mutableStateOf(true) }
    var filterMenuOpen by remember { mutableStateOf(false) }
    val visible = remember(entries, filter) { entries.filter { filter.includes(it.type) } }
    val listState = rememberLazyListState()

    LaunchedEffect(visible.size, autoScroll) {
        if (autoScroll && visible.isNotEmpty()) listState.animateScrollToItem(visible.lastIndex)
    }

    Column {
        Row(verticalAlignment = Alignment.CenterVertically) {
            SectionTitle("Console", Modifier.weight(1f))
            Box {
                TextButton(onClick = { filterMenuOpen = true }) { Text(filter.label) }
                DropdownMenu(expanded = filterMenuOpen, onDismissRequest = { filterMenuOpen = false }) {
                    ConsoleFilter.entries.forEach { option ->
                        DropdownMenuItem(
                            text = { Text(option.label) },
                            onClick = {
                                filter = option
                                filterMenuOpen = false
                            },
                        )
                    }
                }
            }
            FilterChip(selected = autoScroll, onClick = { autoScroll = !autoScroll }, label = { Text("↓") })
        }
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            TextButton(onClick = {
                clipboard.setText(AnnotatedString(Console.plainText(filter)))
                Console.log("📋 Console copied to clipboard")
            }) { Text("Copy") }
            TextButton(onClick = { shareText(context, Console.plainText(filter)) }) { Text("Share") }
            TextButton(onClick = { Console.clear() }) { Text("Clear", color = MaterialTheme.colorScheme.error) }
        }
        Card(Modifier.fillMaxWidth().height(280.dp)) {
            SelectionContainer {
                LazyColumn(state = listState, modifier = Modifier.fillMaxSize().padding(8.dp)) {
                    items(visible, key = { it.id }) { entry ->
                        Text(
                            "[${Console.timeString(entry.timeMillis)}] ${entry.type.prefix} ${entry.message}",
                            fontFamily = FontFamily.Monospace,
                            fontSize = 11.sp,
                            lineHeight = 14.sp,
                            color = entry.type.color(),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun DebugSection() {
    var confirm by remember { mutableStateOf(false) }
    Section(
        "Debug",
        footer = "Wipes WebView cookies and localStorage so the web app re-runs authorize() from scratch (e.g. after switching account).",
    ) {
        TextButton(onClick = { confirm = true }) {
            Text("Clear auth cache", color = MaterialTheme.colorScheme.error)
        }
    }
    if (confirm) {
        AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text("Clear WebView cookies and localStorage?") },
            confirmButton = {
                TextButton(onClick = {
                    confirm = false
                    clearAuthCache()
                }) { Text("Clear", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirm = false }) { Text("Cancel") } },
        )
    }
}

private fun clearAuthCache() {
    Console.log("🧹 Clearing auth cache…")
    WebStorage.getInstance().deleteAllData()
    CookieManager.getInstance().removeAllCookies {
        CookieManager.getInstance().flush()
        Console.log("✅ Auth cache cleared (WebView cookies + storage)", LogType.SUCCESS)
    }
}

private fun shareText(context: Context, text: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
    context.startActivity(Intent.createChooser(send, "Share console"))
}

// MARK: - Building blocks

@Composable
private fun LaunchBar(enabled: Boolean, subtitle: String, onClick: () -> Unit) {
    Surface(tonalElevation = 3.dp) {
        Button(
            onClick = onClick,
            enabled = enabled,
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp, vertical = 10.dp),
        ) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text("▶ Launch", style = MaterialTheme.typography.titleMedium)
                Text(subtitle, style = MaterialTheme.typography.labelSmall, maxLines = 1)
            }
        }
    }
}

@Composable
private fun Section(title: String, footer: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column {
        SectionTitle(title)
        Card(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(12.dp), content = content)
        }
        if (footer != null) {
            Text(
                footer,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(start = 4.dp, top = 6.dp),
            )
        }
    }
}

@Composable
private fun SectionTitle(title: String, modifier: Modifier = Modifier) {
    Text(
        title,
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = modifier.padding(start = 4.dp, bottom = 6.dp),
    )
}

@Composable
private fun InfoRow(label: String, value: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
        Text(label)
        Spacer(Modifier.width(16.dp))
        Text(
            value,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.End,
            modifier = Modifier.weight(1f),
        )
    }
}

@Composable
private fun Segmented(labels: List<String>, selected: Int, onSelect: (Int) -> Unit) {
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        labels.forEachIndexed { index, label ->
            SegmentedButton(
                selected = index == selected,
                onClick = { onSelect(index) },
                shape = SegmentedButtonDefaults.itemShape(index = index, count = labels.size),
            ) {
                Text(label)
            }
        }
    }
}

@Composable
private fun LogType.color(): Color = when (this) {
    LogType.INFO -> MaterialTheme.colorScheme.onSurfaceVariant
    LogType.SUCCESS -> Color(0xFF2E9E4F)
    LogType.ERROR -> MaterialTheme.colorScheme.error
    LogType.WARNING -> Color(0xFFE07B00)
}
