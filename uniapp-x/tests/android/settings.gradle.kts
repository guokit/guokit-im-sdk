// 只为在本机跑插件 Android 端 Kotlin 桥（模型 JSON 出口）的单测：源码直接指向 guokit-im/utssdk/app-android。
// 跑法：../../../android/gradlew -p . testDebugUnitTest（借 SDK 仓的 wrapper）。HBuilderX 不读它。
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "guokit-im-uniappx-android-tests"
