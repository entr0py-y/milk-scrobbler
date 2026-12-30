plugins {
    id("com.android.application")
}

android {
    namespace = "monster.sylk.milkscrobbler"
    compileSdk {
        version = release(37)
    }
    defaultConfig {
        applicationId = "monster.sylk.milkscrobbler"
        minSdk = 27
        targetSdk = 37
        versionCode = 1
        versionName = "1.0"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}
