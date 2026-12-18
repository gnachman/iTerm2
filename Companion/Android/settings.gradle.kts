// iTerm2 Buddy for Android. See docs/android-companion-port.md.
//
// Plain JVM modules, so their tests run without a device:
//   core:  pairing primitives, Noise XK, the transport interface.
//   wire:  the JSON application protocol (CompanionMessages and the chat model).
//   relay: the relay client (WebSocket admission, keepalive, shard resolution).
//   media: media frames, HEVC/H.264 framing, touch mapping.
// whisper: whisper.cpp, built from a pinned release, for on-device dictation.
// app: the Jetpack Compose phone app.
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "iTerm2Buddy"
include(":core", ":wire", ":relay", ":media", ":whisper", ":app")
