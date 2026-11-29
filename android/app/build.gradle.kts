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
        // versionCode = pubspec buildNo（非分包包体，无 abiIndex 乘数）。
        // 历史分包口径 abiIndex×1000+buildNo（2027→2032）随「仅 V8」决策
        // 一起废止（2026-11-29：通用包实测 106M，单 ABI 59M）。
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // 只发布 arm64-v8a（V8 单 ABI）：真机口径，不再兼容历史机型。
        // 限定所有插件层原生库（chromaprint/quickjs/tflite/dartjni）的
        // 打包 ABI——flutter build 的 --target-platform 只管 Dart AOT 与
        // 引擎，管不到这些。
        ndk {
            abiFilters.add("arm64-v8a")
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    packaging {
        jniLibs {
            // 打包期强制排除非 V8 原生库（ndk.abiFilters 对 AAR 预编译 so
            // 不可靠——AGP 历史坑位；此处是最终产物层面的硬保证）。
            excludes += setOf("lib/armeabi-v7a/**", "lib/x86_64/**")
        }
    }

    // 推理模型随包分发（assets/models/yamnet.tflite，批次⑥）；
    // 工件与哈希见 native/PROVENANCE.md（模型加载走普通文件 mmap，
    // 无资产压缩问题）。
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
