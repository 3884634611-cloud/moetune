group = "com.ryanheise.audioservice"
version = "1.0-SNAPSHOT"
val args = listOf("-Xlint:deprecation", "-Xlint:unchecked")

plugins {
    id("com.android.library")
}

tasks.withType<JavaCompile>().configureEach {
    options.compilerArgs.addAll(args)
}

android {
    namespace = "com.ryanheise.audioservice"
    compileSdk = 35

    defaultConfig {
        minSdk = 19
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    lint {
        disable += listOf("InvalidPackage")
    }
}

dependencies {
    implementation("androidx.media:media:1.7.0")
    implementation("androidx.core:core:1.13.1")
}
