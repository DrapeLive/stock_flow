import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.MessageDigest
import java.security.cert.X509Certificate
import javax.naming.ldap.LdapName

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

val releaseSigningVariables = listOf(
    "STOCKFLOW_ANDROID_KEYSTORE",
    "STOCKFLOW_ANDROID_STORE_PASSWORD",
    "STOCKFLOW_ANDROID_KEY_ALIAS",
    "STOCKFLOW_ANDROID_KEY_PASSWORD",
    "STOCKFLOW_ANDROID_SIGNER_SHA256",
)
val releaseSigning = releaseSigningVariables.associateWith {
    providers.environmentVariable(it).orNull?.takeIf { value -> value.isNotBlank() }
}
val releaseKeystore = releaseSigning["STOCKFLOW_ANDROID_KEYSTORE"]?.let { file(it) }

val verifyStockFlowReleaseSigning = tasks.register("verifyStockFlowReleaseSigning") {
    doLast {
        check(!stockflowProductFixture) { "StockFlow fixture builds must use the debug build type." }
        val missing = releaseSigningVariables.filter { releaseSigning[it] == null }
        check(missing.isEmpty()) { "StockFlow Android release signing requires ${missing.joinToString()}." }
        check(releaseKeystore?.isFile == true) { "The configured StockFlow Android release keystore is unavailable." }

        val alias = releaseSigning.getValue("STOCKFLOW_ANDROID_KEY_ALIAS")!!
        val expected = releaseSigning.getValue("STOCKFLOW_ANDROID_SIGNER_SHA256")!!
        check(!alias.equals("androiddebugkey", ignoreCase = true) && expected.matches(Regex("[0-9A-Fa-f]{64}"))) {
            "Configure a release or upload key alias and its certificate SHA-256, using 64 hex digits."
        }
        val certificate = try {
            val keyStore = KeyStore.getInstance(
                releaseKeystore,
                releaseSigning.getValue("STOCKFLOW_ANDROID_STORE_PASSWORD")!!.toCharArray(),
            )
            if (keyStore.isKeyEntry(alias)) keyStore.getCertificate(alias) as? X509Certificate else null
        } catch (_: GeneralSecurityException) {
            null
        } catch (_: IOException) {
            null
        }
        checkNotNull(certificate) { "The configured Android release signing entry is unavailable." }
        check(LdapName(certificate.subjectX500Principal.name).rdns.none {
            it.type.equals("CN", ignoreCase = true) && it.value.toString().equals("Android Debug", ignoreCase = true)
        }) { "A debug certificate cannot sign the StockFlow Android release." }
        val actual = MessageDigest.getInstance("SHA-256").digest(certificate.encoded)
            .joinToString("") { "%02x".format(it) }
        check(actual.equals(expected, ignoreCase = true)) {
            "The Android release keystore certificate does not match the approved SHA-256."
        }
    }
}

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

    signingConfigs {
        create("stockflowRelease") {
            storeFile = releaseKeystore
            storePassword = releaseSigning["STOCKFLOW_ANDROID_STORE_PASSWORD"]
            keyAlias = releaseSigning["STOCKFLOW_ANDROID_KEY_ALIAS"]
            keyPassword = releaseSigning["STOCKFLOW_ANDROID_KEY_PASSWORD"]
        }
    }

    buildTypes {
        debug {
            manifestPlaceholders["stockflowCleartext"] = "true"
        }
        release {
            signingConfig = signingConfigs.getByName("stockflowRelease")
            proguardFiles("proguard-rules.pro")
        }
    }
}

tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    dependsOn(verifyStockFlowReleaseSigning)
}

flutter {
    source = "../.."
}

val releaseRegistrant = file("src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java")
val releaseRegistrantBackup = layout.buildDirectory
    .file("stockflow-release-registrant/GeneratedPluginRegistrant.java")

val restoreReleaseRegistrant = tasks.register("restoreStockFlowReleaseRegistrant") {
    doLast {
        val backup = releaseRegistrantBackup.get().asFile
        if (backup.isFile && releaseRegistrant.isFile) {
            releaseRegistrant.writeText(backup.readText())
            backup.delete()
        }
    }
}

tasks.matching { it.name == "compileReleaseJavaWithJavac" }.configureEach {
    doFirst {
        val backup = releaseRegistrantBackup.get().asFile
        if (backup.isFile && releaseRegistrant.isFile) {
            releaseRegistrant.writeText(backup.readText())
            backup.delete()
        }
        if (releaseRegistrant.isFile) {
            val original = releaseRegistrant.readText()
            if (original.contains("IntegrationTestPlugin")) {
                val registration = Regex(
                    """(?m)^[ \t]*try \{\r?\n[ \t]*flutterEngine\.getPlugins\(\)\.add\(new dev\.flutter\.plugins\.integration_test\.IntegrationTestPlugin\(\)\);\r?\n[ \t]*\} catch \(Exception e\) \{\r?\n[ \t]*Log\.e\(TAG, "Error registering plugin integration_test, dev\.flutter\.plugins\.integration_test\.IntegrationTestPlugin", e\);\r?\n[ \t]*\}""",
                )
                val match = registration.find(original)
                    ?: error("Could not isolate the dev-only integration_test registration.")
                backup.parentFile.mkdirs()
                backup.writeText(original)
                releaseRegistrant.writeText(original.replaceRange(match.range, ""))
            }
        }
    }
    finalizedBy(restoreReleaseRegistrant)
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Match flutter_secure_storage 9.2.4's encrypted preferences provider.
    implementation("androidx.security:security-crypto:1.1.0-alpha06")
}
