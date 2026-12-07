plugins {
    `java-library`
    id("com.vanniktech.maven.publish") version "0.37.0"
}

// 用跑 Gradle 的 JDK 编译（本机与 CI 都是 17），产物按 --release 11 输出：Java 11+ 能用，误用 11 之后的 API 编译即报错。
tasks.withType<JavaCompile>().configureEach {
    options.encoding = "UTF-8"
    options.release.set(11)
}

tasks.withType<Javadoc>().configureEach {
    options.encoding = "UTF-8"
    (options as StandardJavadocDocletOptions).apply {
        charSet = "UTF-8"
        docEncoding = "UTF-8"
        addStringOption("Xdoclint:none", "-quiet")
    }
}

dependencies {
    // 唯一运行时依赖。公开接口里有 Map<String, Object> 形态的通用 JSON，不暴露 Jackson 类型，所以按 implementation。
    implementation("com.fasterxml.jackson.core:jackson-databind:2.18.2")

    testImplementation(platform("org.junit:junit-bom:5.11.4"))
    testImplementation("org.junit.jupiter:junit-jupiter")
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
}

tasks.test {
    useJUnitPlatform()
}

// 发布到 Maven Central（Central Portal）。坐标与 POM 取 gradle.properties 的 GROUP、POM_ARTIFACT_ID、VERSION_NAME、POM_*。
// 签名与账号走环境变量（CI 里由 GitHub Secrets 注入，见 .github/workflows/maven-publish.yml），仓库里不存。
mavenPublishing {
    publishToMavenCentral()
    // 有签名私钥才签（CI 用 ORG_GRADLE_PROJECT_signingInMemoryKey 注入）；本机 publishToMavenLocal 不用配密钥。
    // Central 拒收未签名的构件，所以漏配密钥发不上去，不会悄悄发出未签名的版本。
    if (providers.gradleProperty("signingInMemoryKey").isPresent) {
        signAllPublications()
    }

    pom {
        // 其余 POM 字段在 gradle.properties；中文放这里，gradle.properties 按 ISO-8859-1 读会乱码。
        description.set("guokit IM 的 Java 服务端 SDK：导入用户、签令牌、黑名单与好友、会话设置、代发消息、群与客服管理、回调验签。")
    }
}
