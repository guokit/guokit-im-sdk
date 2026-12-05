package io.github.guokit.im.example

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.guokit.im.ImConnectionState
import io.github.guokit.im.ImConversation
import java.text.SimpleDateFormat
import java.util.Locale

/** 会话列表。点会话进单聊；右上角「+」输入对方用户号开新单聊。示例只演示单聊，群会话不可点。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConversationsScreen(model: AppModel, openChat: (peerId: String, conversationId: Long?, title: String) -> Unit) {
    var askPeer by rememberSaveable { mutableStateOf(false) }
    var newPeer by rememberSaveable { mutableStateOf("") }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("消息") },
                navigationIcon = { TextButton(onClick = { model.startLogout() }) { Text("退出") } },
                actions = { TextButton(onClick = { askPeer = true }) { Text("＋", style = MaterialTheme.typography.titleLarge) } },
            )
        },
    ) { inner ->
        LazyColumn(Modifier.fillMaxSize().padding(inner)) {
            item {
                ConnectionBar(model.connection, "我：${model.me ?: ""}")
                HorizontalDivider()
                Text(
                    "会话（总未读 ${model.totalUnread}）",
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(start = 16.dp, top = 12.dp, bottom = 4.dp),
                )
            }
            if (model.conversations.isEmpty()) {
                item {
                    Text(
                        "还没有会话，点右上角 ＋ 输入对方用户号开始聊天",
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(16.dp),
                    )
                }
            }
            items(model.conversations, key = { it.id }) { c ->
                ConversationRow(c, enabled = !c.isGroup) { openChat(c.peer.userId, c.id, c.title) }
                HorizontalDivider()
            }
        }
    }

    if (askPeer) {
        AlertDialog(
            onDismissRequest = { askPeer = false },
            title = { Text("和谁聊") },
            text = {
                OutlinedTextField(value = newPeer, onValueChange = { newPeer = it }, label = { Text("对方用户号") }, singleLine = true)
            },
            confirmButton = {
                TextButton(onClick = {
                    val p = newPeer.trim()
                    newPeer = ""
                    askPeer = false
                    if (p.isNotEmpty()) openChat(p, model.conversations.firstOrNull { !it.isGroup && it.peer.userId == p }?.id, p)
                }) { Text("开始") }
            },
            dismissButton = { TextButton(onClick = { askPeer = false }) { Text("取消") } },
        )
    }
}

/** 连接状态条：绿点已连接、橙点连接中、红点未连接。 */
@Composable
fun ConnectionBar(state: ImConnectionState, trailing: String = "") {
    val color = when (state) {
        ImConnectionState.CONNECTED -> Color(0xFF34C759)
        ImConnectionState.CONNECTING -> Color(0xFFFF9500)
        ImConnectionState.DISCONNECTED -> Color(0xFFFF3B30)
    }
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(8.dp).background(color, CircleShape))
        Spacer(Modifier.width(6.dp))
        Text(state.label, style = MaterialTheme.typography.bodySmall)
        Spacer(Modifier.weight(1f))
        Text(trailing, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun ConversationRow(c: ImConversation, enabled: Boolean, onClick: () -> Unit) {
    val time = SimpleDateFormat("HH:mm", Locale.getDefault()).format(c.lastMsgAt)
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(c.title, style = MaterialTheme.typography.titleMedium)
            Text(
                c.lastMessage?.preview ?: "",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(time, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (c.unread > 0) {
                Text(
                    "${c.unread}",
                    style = MaterialTheme.typography.labelSmall,
                    color = Color.White,
                    modifier = Modifier
                        .background(if (c.muted) Color.Gray else Color.Red, RoundedCornerShape(50))
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
        }
    }
}
