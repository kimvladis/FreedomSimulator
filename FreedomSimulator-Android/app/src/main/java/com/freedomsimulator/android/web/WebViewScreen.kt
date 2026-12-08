package com.freedomsimulator.android.web

import android.webkit.WebView
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView

/**
 * The WebView inside the safe area (status bar, cutout, navigation bar, keyboard), with the
 * splash and the close button drawn over it.
 */
@Composable
fun WebViewScreen(
    webView: WebView,
    splashVisible: Boolean,
    closeVisible: Boolean,
    onClose: () -> Unit,
) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        AndroidView(
            factory = { webView },
            modifier = Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing),
        )

        AnimatedVisibility(
            visible = splashVisible,
            enter = EnterTransition.None,
            exit = fadeOut(tween(300)),
        ) {
            SplashOverlay()
        }

        AnimatedVisibility(
            visible = closeVisible,
            modifier = Modifier.windowInsetsPadding(WindowInsets.safeDrawing).padding(10.dp),
            enter = fadeIn(tween(400)) + scaleIn(initialScale = 0.8f),
            exit = fadeOut(tween(300)) + scaleOut(targetScale = 0.8f),
        ) {
            CloseButton(onClose)
        }
    }
}

/** Same content as SplashScreenView.swift. */
@Composable
private fun SplashOverlay() {
    Column(
        modifier = Modifier.fillMaxSize().background(Color.Black),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text("🚀", fontSize = 80.sp)
        Spacer(Modifier.height(20.dp))
        Text("Freedom Simulator", color = Color.White, fontSize = 28.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(40.dp))
        CircularProgressIndicator(color = Color.White)
        Spacer(Modifier.height(16.dp))
        Text("Loading...", color = Color.LightGray, fontSize = 16.sp)
    }
}

@Composable
private fun CloseButton(onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .size(44.dp)
            .clip(CircleShape)
            .background(Color.Black.copy(alpha = 0.45f))
            .border(0.5.dp, Color.White.copy(alpha = 0.25f), CircleShape)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Text("✕", color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.Bold)
    }
}
