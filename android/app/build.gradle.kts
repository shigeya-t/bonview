import java.util.Properties

plugins {
  id("com.android.application")
  id("org.jetbrains.kotlin.plugin.compose")
}

// Machine-local settings (see local.properties.example): the release AdMob IDs and signing.
val local = Properties().apply {
  rootProject.file("local.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
}

// Google's test IDs, so development builds never show live ads (real IDs: local.properties, release only).
val testAdMobAppId = "ca-app-pub-3940256099942544~3347511713"
val testBannerUnitId = "ca-app-pub-3940256099942544/9214589741"

// The version is the Apple apps' (macOS/Resources/Info.plist, which version bumps edit together
// with iOS/project.yml): versionName = CFBundleShortVersionString, versionCode = CFBundleVersion.
val appleInfoPlist = rootProject.file("../macOS/Resources/Info.plist").readText()
fun plistString(key: String): String =
  Regex("<key>${Regex.escape(key)}</key>\\s*<string>([^<]+)</string>").find(appleInfoPlist)?.groupValues?.get(1)?.trim()
    ?: error("$key not found in macOS/Resources/Info.plist")
val appVersionName = plistString("CFBundleShortVersionString")
val appVersionCode = plistString("CFBundleVersion").toIntOrNull()
  ?: error("CFBundleVersion in macOS/Resources/Info.plist is not a whole number")

// ABIs to build: phones and tablets are arm64, many Android TV boxes run 32-bit systems
// (armeabi-v7a), x86_64 is for emulators on Intel hosts. `-Pabis=arm64-v8a` builds one only.
// The same list, in the same order, as the scripts' defaults: another one rebuilds FFmpeg.
val abis = (findProperty("abis") as String? ?: "arm64-v8a,x86_64,armeabi-v7a").split(",").map { it.trim() }

android {
  namespace = "io.github.shigeya_t.bonview"
  compileSdk = 37

  defaultConfig {
    applicationId = "io.github.shigeya_t.bonview"
    // The native core is built for API 28 (scripts/build_android_native.sh).
    minSdk = 28
    targetSdk = 37
    versionCode = appVersionCode
    versionName = appVersionName
    ndk { abiFilters += abis }
    manifestPlaceholders["admobAppId"] = testAdMobAppId
    buildConfigField("String", "BANNER_UNIT_ID", "\"$testBannerUnitId\"")
  }

  signingConfigs {
    local.getProperty("signing.storeFile")?.let { path ->
      create("release") {
        storeFile = file(path)
        storePassword = local.getProperty("signing.storePassword")
        keyAlias = local.getProperty("signing.keyAlias")
        keyPassword = local.getProperty("signing.keyPassword")
      }
    }
  }

  buildTypes {
    release {
      isMinifyEnabled = true
      isShrinkResources = true
      proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
      signingConfig = signingConfigs.findByName("release")
      local.getProperty("admob.appId")?.let { manifestPlaceholders["admobAppId"] = it }
      local.getProperty("admob.bannerUnitId")?.let { buildConfigField("String", "BANNER_UNIT_ID", "\"$it\"") }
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
      jniLibs.directories.add(layout.buildDirectory.dir("jniLibs").get().asFile.path)
      assets.directories.add(layout.buildDirectory.dir("licenseAssets").get().asFile.path)
    }
  }
}

// The Swift core, FFmpeg and libc++_shared.so, built with the Swift SDK for Android.
val buildNative = tasks.register<Exec>("buildNative") {
  workingDir = rootProject.file("..")
  commandLine("scripts/build_android_native.sh", layout.buildDirectory.dir("jniLibs").get().asFile.path)
  environment("ABIS", abis.joinToString(" "))
}
// Licence texts for the licence screen: BonView's, the ARIB gaiji table's and FFmpeg's (unpacked
// by scripts/build_ffmpeg_android.sh, which buildNative runs).
val licenseAssets = tasks.register<Copy>("licenseAssets") {
  dependsOn(buildNative)
  into(layout.buildDirectory.dir("licenseAssets/licenses"))
  from(rootProject.file("../LICENSE")) { rename { "BonView-LICENSE.txt" } }
  from(rootProject.file("../Resources/Licenses"))
  from(rootProject.file("../build/ffmpeg-android/FFmpeg")) { into("FFmpeg") }
}
tasks.named("preBuild") { dependsOn(buildNative, licenseAssets) }

dependencies {
  val composeBom = platform("androidx.compose:compose-bom:2026.09.00")
  implementation(composeBom)
  implementation("androidx.compose.material3:material3")
  implementation("androidx.compose.material:material-icons-extended")
  implementation("androidx.compose.ui:ui-tooling-preview")
  debugImplementation("androidx.compose.ui:ui-tooling")
  implementation("androidx.activity:activity-compose:1.13.0")
  implementation("androidx.lifecycle:lifecycle-runtime-compose:2.11.0")
  implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.11.0")
  implementation("androidx.core:core-ktx:1.19.1")
  implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
  // Ads (with UMP for consent), as in the iOS app.
  implementation("com.google.android.gms:play-services-ads:25.5.0")
  implementation("com.google.android.ump:user-messaging-platform:3.2.0")
  // The ads SDK brings WorkManager 2.7, whose database R8 strips from a release build.
  implementation("androidx.work:work-runtime:2.11.2")
  // and Fragment 1.1, whose activity-result handling lint rejects (MainActivity asks for a permission).
  implementation("androidx.fragment:fragment:1.9.1")
}
