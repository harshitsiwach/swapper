import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("com.google.devtools.ksp")
}

val localConfig = Properties().apply {
    val file = rootProject.file("local.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}
val privyIds = listOf("PRIVY_APP_ID", "PRIVY_CLIENT_ID").associateWith { name ->
    val id = (providers.environmentVariable(name).orNull ?: localConfig.getProperty(name, "")).trim()
    require(id.matches(Regex("[A-Za-z0-9_-]{0,128}"))) { "$name must be a public Privy identifier." }
    id
}
val walletConnectProject = providers.environmentVariable("WALLETCONNECT_PROJECT_ID").orNull
    ?: localConfig.getProperty("WALLETCONNECT_PROJECT_ID", "")
require(walletConnectProject.isEmpty() || walletConnectProject.matches(Regex("[a-fA-F0-9]{32}"))) {
    "WALLETCONNECT_PROJECT_ID must be a 32-character hexadecimal Reown project ID."
}
val perpsLiveHost = providers.environmentVariable("SWAPPER_PERPS_LIVE_HOST").orNull.orEmpty()
require(perpsLiveHost.isEmpty() || perpsLiveHost.matches(Regex("[a-z0-9.-]+\\.[a-z]{2,}")))

android {
    namespace = "com.swapper.android"
    compileSdk = 35
    defaultConfig {
        applicationId = "com.swapper.android"
        minSdk = 28
        targetSdk = 35
        versionCode = 1
        versionName = "0.1"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        buildConfigField("String", "WALLETCONNECT_PROJECT_ID", "\"$walletConnectProject\"")
        buildConfigField("String", "PERPS_LIVE_HOST", "\"$perpsLiveHost\"")
        privyIds.forEach { (name, value) -> buildConfigField("String", name, "\"$value\"") }
    }
    buildFeatures { compose = true; buildConfig = true }
    packaging.resources.excludes += "META-INF/versions/9/OSGI-INF/MANIFEST.MF"
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin { jvmToolchain(17) }

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2025.05.01")
    implementation(composeBom)
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-core")
    implementation("com.solanamobile:mobile-wallet-adapter-clientlib-ktx:2.0.8")
    implementation("io.privy:privy-core:0.20.1")
    implementation(platform("com.reown:android-bom:1.6.13"))
    implementation("com.reown:android-core")
    implementation("com.reown:sign")
    implementation("com.google.mlkit:genai-prompt:1.0.0")
    implementation("com.google.mlkit:genai-schema:1.0.0")
    ksp("com.google.mlkit:genai-schema-compiler:1.0.0")
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
    implementation("org.bouncycastle:bcprov-jdk18on:1.79")
    implementation("com.squareup.okhttp3:okhttp:5.1.0")
    implementation("org.msgpack:msgpack-core:0.9.11")
    implementation("org.web3j:crypto:4.9.8-hotfix")
    implementation("androidx.work:work-runtime-ktx:2.10.1")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.7.3")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250517")
    androidTestImplementation(composeBom)
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}
