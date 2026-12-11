pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    // The same Android plugin the phone app is made with, so nothing new is fetched.
    id("com.android.application") version "9.1.0" apply false
}

dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "precis-tv"
include(":app")
