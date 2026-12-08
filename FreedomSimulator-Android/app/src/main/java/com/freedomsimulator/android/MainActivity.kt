package com.freedomsimulator.android

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.freedomsimulator.android.ui.MainScreen
import com.freedomsimulator.android.web.WebViewActivity

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            MainScreen(
                onLaunch = { url, endpoint -> startActivity(WebViewActivity.intent(this, url, endpoint)) },
            )
        }
    }
}
