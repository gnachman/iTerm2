plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
}

// Bytecode targets Java 17 so the Android app can consume this module.
java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        allWarningsAsErrors.set(true)
    }
}

dependencies {
    api(project(":core"))
    // core keeps OkHttp as an implementation detail; the relay client uses it directly.
    implementation(libs.okhttp)
    testImplementation(libs.junit)
    testImplementation(libs.coroutines.test)
    testImplementation(libs.okhttp.mockwebserver)
    // core's test helpers (loopback transport, resource loading).
    testImplementation(testFixtures(project(":core")))
}

// The live relay test talks to a real relay (wrangler dev), so the default
// test task leaves it out and stays hermetic. Run it with tools/run_relay_live.sh,
// or directly: ./gradlew :relay:liveTest -PrelayTestOrigin=http://127.0.0.1:8787
// (plus -PrelayTestAttestedOrigin=... for a relay with attestation required).
tasks.named<Test>("test") {
    exclude("**/*LiveTest.class")
}

tasks.register<Test>("liveTest") {
    description = "Runs the end-to-end test against a locally running relay."
    group = "verification"
    val testSourceSet = sourceSets["test"]
    testClassesDirs = testSourceSet.output.classesDirs
    classpath = testSourceSet.runtimeClasspath
    include("**/*LiveTest.class")
    val origin = providers.gradleProperty("relayTestOrigin").orElse("")
    val attestedOrigin = providers.gradleProperty("relayTestAttestedOrigin").orElse("")
    systemProperty("relay.test.origin", origin.get())
    systemProperty("relay.test.attestedOrigin", attestedOrigin.get())
    // Always rerun: the result depends on an external server, not on inputs.
    outputs.upToDateWhen { false }
    testLogging {
        events("passed", "skipped", "failed")
        showStandardStreams = true
    }
}
