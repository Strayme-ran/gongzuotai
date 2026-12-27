plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.local.gongzuotai"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.local.gongzuotai"
        // 安卓 7.0 及以上；生物识别与 WorkManager 均在该版本以上稳定可用
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        //
        // 版本体系约定（2026-10-27 起）：
        //   只发布「通用包（fat）」一种产物，不再发布 split 分包。
        //   versionCode 基数必须恒大于历史上任何 split 分包（armv7 +1000 / arm64 +2000 / x86_64 +4000
        //   曾产生 1024/2024/4024 等版本号），否则先装过分包的用户再装通用包会被系统判定为降级。
        //   故当前版本号直接以 5025 起步（> 历史最高 4024），后续每次递增 1。
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            storeFile = file("keystore/gongzuotai.jks")
            storePassword = "gongzuotai"
            keyAlias = "gongzuotai"
            keyPassword = "gongzuotai"
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    packaging {
        // 压缩 APK 内的原生库（安装时解压），减小分发体积
        jniLibs {
            useLegacyPackaging = true
        }
    }
}

dependencies {
    // 本地离线提醒：WorkManager 后台稳定调度
    implementation("androidx.work:work-runtime-ktx:2.9.1")
    // 指纹 / 面容解锁
    implementation("androidx.biometric:biometric:1.1.0")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
        apiVersion = org.jetbrains.kotlin.gradle.dsl.KotlinVersion.KOTLIN_2_4
        languageVersion = org.jetbrains.kotlin.gradle.dsl.KotlinVersion.KOTLIN_2_4
    }
}

flutter {
    source = "../.."
}
