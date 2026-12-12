group = "io.github.areeb111.bunny_stream_player"
version = "0.1.0"

buildscript {
    val kotlinVersion = "2.4.0"
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:9.1.0")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

android {
    namespace = "io.github.areeb111.bunny_stream_player"

    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
        getByName("test") {
            java.srcDirs("src/test/kotlin")
        }
    }

    defaultConfig {
        // Bunny Stream Android SDK requirement.
        minSdk = 26
        consumerProguardFiles("consumer-rules.pro")
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            isReturnDefaultValues = true
            all {
                it.useJUnitPlatform()

                it.outputs.upToDateWhen { false }

                it.testLogging {
                    events("passed", "skipped", "failed", "standardOut", "standardError")
                    showStandardStreams = true
                }
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

// Pinned Bunny Stream Android SDK (Maven Central: net.bunny:player / net.bunny:api).
val bunnySdkVersion = "4.2.2"

dependencies {
    implementation("net.bunny:player:$bunnySdkVersion")
    // `api` is only a runtime dependency of `player`; the plugin calls
    // BunnyStreamApi / BunnyStreamConfig directly, so it needs it on the compile classpath.
    implementation("net.bunny:api:$bunnySdkVersion")
    // The player Activity is an AppCompatActivity with the plugin's own AppCompat theme, so
    // the host app does not need an AppCompat theme. Same version the SDK pulls in.
    implementation("androidx.appcompat:appcompat:1.8.0")
    implementation("androidx.core:core-ktx:1.18.0")
    // The gesture overlay talks to the SDK's player view, a media3 PlayerView (show / hide the
    // controller, find its bottom bar). `player` only has media3-ui at runtime. Same version as
    // the SDK's own dependency.
    implementation("androidx.media3:media3-ui:1.10.1")
    testImplementation("org.jetbrains.kotlin:kotlin-test")
    testImplementation("org.mockito:mockito-core:5.0.0")
}
