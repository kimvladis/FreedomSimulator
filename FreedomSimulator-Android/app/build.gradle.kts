import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}

// Machine-local settings, the Android twin of Development.xcconfig: local.properties is
// gitignored. An environment variable of the same name works too (CI).
val localProperties = Properties().apply {
    val file = rootProject.file("local.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

fun setting(key: String): String = localProperties.getProperty(key) ?: System.getenv(key) ?: ""

fun String.asBuildConfigString(): String = "\"" + replace("\\", "\\\\").replace("\"", "\\\"") + "\""

android {
    namespace = "com.freedomsimulator.android"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.freedomsimulator.android"
        minSdk = 26
        targetSdk = 35
        versionCode = 1
        versionName = "1.1"

        // Empty means "use the default in AppConfig" (prod hermes / prod apollo).
        buildConfigField("String", "FREEDOM_API_ENDPOINT", setting("FREEDOM_API_ENDPOINT").asBuildConfigString())
        buildConfigField("String", "FREEDOM_MINIAPP_URL", setting("FREEDOM_MINIAPP_URL").asBuildConfigString())
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".dev"
            manifestPlaceholders["appLabel"] = "Freedom (Dev)"
        }
        release {
            isMinifyEnabled = false
            manifestPlaceholders["appLabel"] = "Freedom Simulator"
            // Internal QA tool: sign release with the debug key so it installs without a keystore.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    sourceSets {
        getByName("main") {
            // Shared with the iOS app instead of copied, both landing at the assets root:
            // the bridge script, and the QA fixtures (the flat layout MockResponseStore reads on iOS).
            assets.srcDir("../../Shared/bridge")
            assets.srcDir("../../FreedomSimulator-iOS/Mocks")
        }
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.webkit)
    implementation(libs.okhttp)
    implementation(libs.kotlinx.coroutines.android)
    debugImplementation(libs.androidx.compose.ui.tooling)

    testImplementation(libs.junit)
    // Android's org.json is a stub in local unit tests; use the real one there.
    testImplementation(libs.org.json)
}
