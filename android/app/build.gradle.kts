import java.util.Properties

plugins {
  id("com.android.application")
  id("org.jetbrains.kotlin.plugin.compose")
}

// Machine-local settings (see local.properties.example): signing.
val local = Properties().apply {
  rootProject.file("local.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
}

// ABIs to build: devices are arm64; x86_64 is for emulators on Intel hosts. `-Pabis=arm64-v8a`
// builds one only.
val abis = (findProperty("abis") as String? ?: "arm64-v8a,x86_64").split(",").map { it.trim() }

android {
  namespace = "io.github.shigeya_t.bonview"
  compileSdk = 37

  defaultConfig {
    applicationId = "io.github.shigeya_t.bonview"
    // The native core is built for API 28 (scripts/build_android_native.sh).
    minSdk = 28
    targetSdk = 37
    versionCode = 1
    versionName = "0.1.0"
    ndk { abiFilters += abis }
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
    }
  }

  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }

  buildFeatures {
    compose = true
  }

  sourceSets {
    getByName("main") {
      jniLibs.directories.add(layout.buildDirectory.dir("jniLibs").get().asFile.path)
    }
  }
}

// The Swift core, FFmpeg and libc++_shared.so, built with the Swift SDK for Android.
val buildNative = tasks.register<Exec>("buildNative") {
  workingDir = rootProject.file("..")
  commandLine("scripts/build_android_native.sh", layout.buildDirectory.dir("jniLibs").get().asFile.path)
  environment("ABIS", abis.joinToString(" "))
}
tasks.named("preBuild") { dependsOn(buildNative) }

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
}
