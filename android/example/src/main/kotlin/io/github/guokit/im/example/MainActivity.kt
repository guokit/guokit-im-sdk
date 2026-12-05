// guokit IM Android 示例 App
//
// 演示 `GuokitIM` 的最小用法：登录、会话列表、单聊（文字、系统图片选择器发图、长按撤回、失败点重发、进页标已读、对方已读）、连接状态。
// 只为演示与本机联调，不是 SDK 的一部分，不发布。最低 Android 7.0（API 24），Jetpack Compose。
//
// 打开与运行
//   1. Android Studio 打开 `android/`（整个 Gradle 工程），运行配置选 `example`。它以 `project(":guokit-im")` 依赖 SDK，
//      改了 `guokit-im/src` 重新运行就生效。
//   2. 命令行：`cd android && ./gradlew :example:installDebug`（装到已连接的模拟器 / 手机）。
//      `:example:assembleRelease` 出开了 R8 混淆的包（debug 签名），用来验证 SDK 的混淆规则。
//
// 填什么（登录页三项）
//   - IM 服务地址：模拟器连本机默认 `http://10.0.2.2:8080`（10.0.2.2 是模拟器访问宿主机的地址）。
//     明文 http 只放行 10.0.2.2 与 127.0.0.1（见 res/xml/network_security_config.xml）；真机请连 https 的测试服。
//   - 用户号：接入方的用户 id。
//   - IM 令牌：由接入方后端调 `POST /api/im/v1/server/users/{user_id}/token` 签发（见接入文档），这里直接粘贴。
//     示例没有后端，令牌过期后服务端会断开，回登录页换一个即可。
//   正式 App 不要让用户填令牌：在 `ImConfig.tokenProvider` 里调自家后端取，SDK 会在过期前自动换新。
//
// 也可以用启动参数预填（`IM_AUTOLOGIN true` 表示启动即登录），免得在模拟器里敲长令牌：
//   adb shell am start -n io.github.guokit.im.example/.MainActivity \
//     --es IM_BASE http://10.0.2.2:8080 --es IM_USER u1 --es IM_TOKEN <令牌> --ez IM_AUTOLOGIN true
//
// 说明
//   - 撤回、对方已读、文件与视频要在 IM 后台「IM 设置」里打开，默认关闭；没开时示例不显示「撤回」、不显示「已读 / 未读」。
//   - 两个账号互发：开两台模拟器各登录一个用户，或一台模拟器 + 另一端（iOS / Flutter / JS 示例、curl 调接口）。
//   - 选图用系统图片选择器（PickVisualMedia，不需要存储权限），转成 JPEG 后用 `sendImage(to, bytes, filename)` 字节版发送。
//   - 示例保持默认 `disconnectInBackground = true`：切到后台断开长连接、回前台重连并补拉。
package io.github.guokit.im.example

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue

class MainActivity : ComponentActivity() {
    private val model: AppModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val prefill = LoginPrefill(
            base = intent.getStringExtra("IM_BASE"),
            user = intent.getStringExtra("IM_USER"),
            token = intent.getStringExtra("IM_TOKEN"),
            // 转屏重建时不再自动登录一次。
            autoLogin = savedInstanceState == null && intent.getBooleanExtra("IM_AUTOLOGIN", false),
        )
        setContent {
            MaterialTheme {
                // 当前打开的单聊：对方用户号与会话 id（新会话首条消息成功前没有 id）。
                var chatPeer by rememberSaveable { mutableStateOf<String?>(null) }
                var chatConvId by rememberSaveable { mutableStateOf<Long?>(null) }
                var chatTitle by rememberSaveable { mutableStateOf("") }
                LaunchedEffect(model.me) { if (model.me == null) chatPeer = null }

                val peer = chatPeer
                when {
                    model.me == null -> LoginScreen(model, prefill)
                    peer != null -> ChatScreen(model, peerId = peer, initialConversationId = chatConvId, title = chatTitle) {
                        chatPeer = null
                        chatConvId = null
                    }
                    else -> ConversationsScreen(model) { p, id, title ->
                        chatPeer = p
                        chatConvId = id
                        chatTitle = title
                    }
                }

                model.error?.let { msg ->
                    AlertDialog(
                        onDismissRequest = { model.error = null },
                        title = { Text("出错了") },
                        text = { Text(msg) },
                        confirmButton = { TextButton(onClick = { model.error = null }) { Text("好") } },
                    )
                }
            }
        }
    }
}
