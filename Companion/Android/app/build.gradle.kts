plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

android {
    namespace = "com.googlecode.iterm2.companion.app"
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }

    // The NDK that built the whisper module; without one, AGP packages native libraries unstripped.
    ndkVersion = "30.0.16248370"

    defaultConfig {
        // Matches the iOS bundle identifier.
        applicationId = "com.googlecode.iterm2.companion"
        minSdk = 29
        targetSdk = 36
        versionCode = 1
        versionName = "0.1"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    buildTypes {
        debug {
            // For testing a push relay that isn't deployed yet:
            // ./gradlew -PpushRelayUrl=https://host:port installDebug
            val pushRelay = (project.findProperty("pushRelayUrl") as String?).orEmpty()
            buildConfigField("String", "PUSH_RELAY_URL", "\"$pushRelay\"")
        }
        release {
            isMinifyEnabled = false
            buildConfigField("String", "PUSH_RELAY_URL", "\"\"")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    lint {
        // Warnings fail the build, like compiler warnings do.
        warningsAsErrors = true
        abortOnError = true
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    testOptions {
        // BuddyLog writes to android.util.Log, a stub in JVM unit tests.
        unitTests.isReturnDefaultValues = true
    }

    packaging {
        jniLibs {
            // Extracted to the native library folder, where ggml looks for its CPU backends.
            useLegacyPackaging = true
            // whisper.cpp builds its parakeet model library unconditionally; nothing here loads it.
            excludes += "**/libparakeet.so"
        }
        resources {
            excludes += setOf("META-INF/versions/9/OSGI-INF/MANIFEST.MF", "META-INF/DEPENDENCIES")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        allWarningsAsErrors.set(true)
    }
}

dependencies {
    implementation(project(":core"))
    implementation(project(":wire"))
    implementation(project(":relay"))
    implementation(project(":media"))
    implementation(project(":whisper"))

    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.ui.tooling.preview)
    implementation(libs.compose.material3)
    implementation(libs.compose.material.icons)
    implementation(libs.activity.compose)
    implementation(libs.lifecycle.viewmodel.compose)
    implementation(libs.lifecycle.runtime.compose)
    implementation(libs.lifecycle.process)
    implementation(libs.navigation.compose)
    implementation(libs.core.ktx)
    implementation(libs.work.runtime)
    implementation(libs.camerax.camera2)
    implementation(libs.camerax.lifecycle)
    implementation(libs.camerax.view)
    implementation(libs.zxing.core)
    implementation(libs.unifiedpush.connector)
    debugImplementation(libs.compose.ui.tooling)

    testImplementation(libs.junit)
    testImplementation(libs.coroutines.test)
    testImplementation(testFixtures(project(":core")))
    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.junit)
    androidTestImplementation(libs.coroutines.test)
}
