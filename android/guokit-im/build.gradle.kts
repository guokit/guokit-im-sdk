import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.dsl.KotlinVersion

plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.maven.publish)
}

android {
    namespace = "io.github.guokit.im"
    compileSdk = 36

    defaultConfig {
        minSdk = 24
        consumerProguardFiles("consumer-rules.pro")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
    }
}

kotlin {
    explicitApi()
    // POM 里的 kotlin-stdlib 不跟编译器走 2.2：Kotlin 2.0 的接入方读不了 2.2 的元数据。取 coroutines 本身要的 2.1.0。
    coreLibrariesVersion = "2.1.0"
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
        // 接入方 Kotlin 2.0+ 能读本库的元数据。
        apiVersion.set(KotlinVersion.KOTLIN_2_0)
        languageVersion.set(KotlinVersion.KOTLIN_2_0)
    }
}

dependencies {
    api(libs.kotlinx.coroutines.android)
    // 公开接口里有 OkHttpClient（ImConfig.httpClient、长连接工厂），显式以 api 暴露；版本与 centrifuge-java 传递的一致。
    api(libs.okhttp)
    implementation(libs.centrifuge.java)

    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.robolectric)
}

// 发布到 Maven Central（Central Portal）。坐标取 gradle.properties 的 GROUP、VERSION_NAME，构件名为模块名 guokit-im。
// 签名与账号走环境变量（CI 里由 GitHub Secrets 注入，见 .github/workflows/maven-publish.yml），仓库里不存。
mavenPublishing {
    publishToMavenCentral()
    // 有签名私钥才签（CI 用 ORG_GRADLE_PROJECT_signingInMemoryKey 注入）；本机 publishToMavenLocal 不用配密钥。
    // Central 拒收未签名的构件，所以漏配密钥发不上去，不会悄悄发出未签名的版本。
    if (providers.gradleProperty("signingInMemoryKey").isPresent) {
        signAllPublications()
    }

    pom {
        name.set("guokit IM Android SDK")
        description.set("guokit IM 的 Android 原生客户端 SDK：单聊、群聊、八种消息、撤回、已读、会话与未读、多端同步、离线推送。")
        inceptionYear.set("2026")
        url.set("https://github.com/guokit/guokit-im-sdk")
        licenses {
            license {
                name.set("MIT License")
                url.set("https://opensource.org/licenses/MIT")
                distribution.set("repo")
            }
        }
        developers {
            developer {
                id.set("guokit")
                name.set("guokit")
                url.set("https://github.com/guokit")
            }
        }
        scm {
            url.set("https://github.com/guokit/guokit-im-sdk")
            connection.set("scm:git:https://github.com/guokit/guokit-im-sdk.git")
            developerConnection.set("scm:git:ssh://git@github.com/guokit/guokit-im-sdk.git")
        }
    }
}
