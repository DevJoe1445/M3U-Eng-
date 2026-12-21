import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

val localProperties = Properties()
val localPropertiesFile = rootProject.file("local.properties")
if (localPropertiesFile.exists()) {
    localPropertiesFile.inputStream().use { localProperties.load(it) }
}

val envValues = rootProject.file("../.env").takeIf { it.isFile }?.readLines()
    ?.filterNot { it.isBlank() || it.trimStart().startsWith("#") }
    ?.map { it.substringAfter("=", it).trim().trim('"', '\'') }
    .orEmpty()
val envSupabaseUrl = envValues.firstOrNull { it.contains("https://") && it.contains(".supabase.co") }
    ?.let { it.substring(it.indexOf("https://")).substringBefore("/rest/v1").trimEnd('/') }
val envPublishableKey = envValues.firstOrNull { it.startsWith("sb_publishable_") }

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("keystore.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

fun escapedBuildConfig(value: String): String =
    "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

android {
    namespace = "com.devjoe.kingtv"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.devjoe.kingtv"
        minSdk = 23
        targetSdk = 35
        versionCode = 2
        versionName = "1.1.0"
        buildConfigField(
            "String",
            "SUPABASE_URL",
            escapedBuildConfig(
                localProperties.getProperty("supabase.url")
                    ?: System.getenv("SUPABASE_URL")
                    ?: envSupabaseUrl
                    ?: ""
            )
        )
        buildConfigField(
            "String",
            "SUPABASE_ANON_KEY",
            escapedBuildConfig(
                localProperties.getProperty("supabase.anonKey")
                    ?: System.getenv("SUPABASE_ANON_KEY")
                    ?: envPublishableKey
                    ?: ""
            )
        )
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
        }
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }

    buildFeatures {
        buildConfig = true
        compose = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.5.1")
    implementation("androidx.media3:media3-ui:1.5.1")
    implementation("io.coil-kt:coil-compose:2.7.0")
}
