plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    // 这台机器上 lintVitalAnalyzeRelease 会卡死（跑十分钟不动），
    // 发布构建不需要它：静态检查在开发时单独跑。
    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }

    namespace = "app.remindsync.remindsync"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Required by flutter_local_notifications: it uses java.time and friends,
        // which only exist from API 26. Desugaring backfills them so the plugin works
        // on minSdk 24 instead of crashing at runtime.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.remindsync"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Backport of the Java 8+ APIs that flutter_local_notifications relies on.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Android 12+ 的 Cached App Freezer 会把整个进程冻住，Dart 定时器随之停摆，
    // 权限再多也绕不过去。后台检查改由系统的 WorkManager 排：它由系统唤醒进程，
    // 冻结 / 「上滑杀进程」都不影响下一轮。15 分钟是 PeriodicWork 的系统下限。
    implementation("androidx.work:work-runtime-ktx:2.9.1")
}
