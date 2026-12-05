package io.github.guokit.im.example

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** 启动参数预填（见 MainActivity 文件头）。 */
data class LoginPrefill(val base: String?, val user: String?, val token: String?, val autoLogin: Boolean)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LoginScreen(model: AppModel, prefill: LoginPrefill) {
    var base by rememberSaveable { mutableStateOf(prefill.base ?: "http://10.0.2.2:8080") }
    var user by rememberSaveable { mutableStateOf(prefill.user ?: "") }
    var token by rememberSaveable { mutableStateOf(prefill.token ?: "") }

    val baseOk = base.trim().toHttpUrlOrNull() != null
    val canLogin = !model.busy && user.isNotBlank() && token.isNotBlank() && baseOk
    fun login() = model.startLogin(base.trim(), user.trim(), token.trim())

    LaunchedEffect(Unit) {
        if (prefill.autoLogin && canLogin) login()
    }

    Scaffold(topBar = { TopAppBar(title = { Text("guokit IM 示例") }) }) { inner ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(inner)
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            OutlinedTextField(
                value = base,
                onValueChange = { base = it },
                label = { Text("IM 服务地址") },
                supportingText = { Text("模拟器连本机填 10.0.2.2；明文 http 只放行 10.0.2.2 与 127.0.0.1。") },
                isError = !baseOk,
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false),
                modifier = Modifier.fillMaxWidth(),
            )
            OutlinedTextField(
                value = user,
                onValueChange = { user = it },
                label = { Text("用户号") },
                singleLine = true,
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false),
                modifier = Modifier.fillMaxWidth(),
            )
            OutlinedTextField(
                value = token,
                onValueChange = { token = it },
                label = { Text("IM 令牌") },
                supportingText = { Text("由接入方后端调 POST /api/im/v1/server/users/{user_id}/token 签发，这里直接粘贴。") },
                textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false),
                minLines = 3,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 96.dp),
            )
            Button(onClick = { login() }, enabled = canLogin, modifier = Modifier.fillMaxWidth()) {
                Text(if (model.busy) "登录中…" else "登录")
            }
        }
    }
}
