plugins {
    id("com.android.application")
}

// Précis for a television: a screensaver that shows the helper's TV page.
// Plain Java on Android's own classes, with no outside packages, so it is
// small and runs on any TV (32-bit or 64-bit).
android {
    namespace = "com.clayaiken.precis.tv"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.clayaiken.precis.tv"
        minSdk = 26
        targetSdk = 34
        versionCode = 1
        versionName = "1.0"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildTypes {
        release {
            // Installed straight from its file, like the phone app, and
            // signed the same way: with the key of the environment that
            // made it.
            signingConfig = signingConfigs.getByName("debug")
            isMinifyEnabled = false
        }
    }

    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }
}
