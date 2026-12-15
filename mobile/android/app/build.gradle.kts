plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val stockflowProductFixture = providers.gradleProperty("stockflowProductFixture").orNull == "true"
val stockflowCatalogueFixture = stockflowProductFixture &&
    providers.gradleProperty("stockflowCatalogueFixture").orNull == "true"
val stockflowCapacityFixture = stockflowProductFixture &&
    providers.gradleProperty("stockflowCapacityFixture").orNull == "true"

// The isolated fixture uses its own package and has no Firebase credentials.
if (!stockflowProductFixture && file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

android {
    namespace = "com.xlapparals.stock_flow_admin"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = if (stockflowCapacityFixture) "28.2.13676358" else "27.0.12077973"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = when {
            stockflowCapacityFixture -> "com.xlapparals.stock_flow_admin.fixture.capacity"
            stockflowCatalogueFixture -> "com.xlapparals.stock_flow_admin.fixture.catalogue"
            stockflowProductFixture -> "com.xlapparals.stock_flow_admin.fixture"
            else -> "com.xlapparals.stock_flow_admin"
        }
        manifestPlaceholders["stockflowLabel"] = when {
            stockflowCapacityFixture -> "XL Apparals Capacity Test"
            stockflowCatalogueFixture -> "XL Apparals Catalogue Test"
            stockflowProductFixture -> "XL Apparals Test"
            else -> "Xl Apparals"
        }
        manifestPlaceholders["stockflowCleartext"] = stockflowProductFixture.toString()
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        debug {
            manifestPlaceholders["stockflowCleartext"] = "true"
        }
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles("proguard-rules.pro")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
