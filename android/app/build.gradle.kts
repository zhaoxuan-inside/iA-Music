plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.hardstone.iamusic"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.hardstone.iamusic"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // versionCode 用插件原生口径：arm64 = abiIndex(2)×1000 + buildNo
        // （build 32 → 2032）。历史发版线 2027→2031 与此单调一致；
        // build.ps1 注释里的「buildNo×1000+2」从未对过账（2026-11 实测：
        // 自算覆写会被插件前置乘数二次叠加出 34002），文档已校正。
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

    // Universal APK: arm64-v8a + x86_64（模拟器/全设备统一验证）。
    // 推理模型不随包分发：在线下载 + data 层 ModelStore 管理
    // （见 native/PROVENANCE.md；模型加载走普通文件 mmap，无资产压缩问题）。
}

dependencies {
    // TensorFlow Lite 经典运行时（LiteRT 的原版坐标）：音频嵌入向量推理
    // （ia_music/embedding 通道；模型工件与哈希见 native/PROVENANCE.md）。
    // 不用 com.google.ai.edge.litert:litert 2.x——其 litert-api 传递拖入
    // play:ai-delivery(alpha) → asset-delivery → work-runtime 2.9.1（连带
    // room-runtime 与 WorkManagerInitializer 进入 androidx.startup 启动链）
    // + guava + lifecycle 2.10 强制升级，进程启动面远超 v0.0.17 基线，
    // 一加 Ace 2 真机点开即闪退；经典构件只含 Interpreter + 本地库，
    // 零 AndroidX 拖累，EmbeddingEngine 的 org.tensorflow.lite.Interpreter
    // API（runForMultipleInputsOutputs/getOutputTensor 等）原样兼容。
    implementation("org.tensorflow:tensorflow-lite:2.17.0")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
