package io.github.guokit.im.example

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.util.LruCache
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import io.github.guokit.im.GuokitIM
import io.github.guokit.im.ImMessage
import io.github.guokit.im.ImMessageStatus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.ByteArrayOutputStream

/** 单聊页：消息列表、发文字、发图片、长按撤回、失败点重发；进页与收到新消息时标已读。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatScreen(model: AppModel, peerId: String, initialConversationId: Long?, title: String, onBack: () -> Unit) {
    val im = model.im ?: return
    val context = LocalContext.current
    var conversationId by remember(peerId) { mutableStateOf(initialConversationId) }
    val messages = remember(peerId) { mutableStateListOf<ImMessage>() }
    var draft by rememberSaveable { mutableStateOf("") }
    val listState = rememberLazyListState()

    BackHandler(onBack = onBack)

    /** 这条消息属于本单聊吗（首条消息成功前还没有会话 id，按对方用户号判断）。 */
    fun belongs(m: ImMessage): Boolean = m.groupId == null && (if (m.isSelf) m.to == peerId else m.from == peerId)

    fun upsert(m: ImMessage) {
        if (conversationId == null && m.conversationId != null) conversationId = m.conversationId
        val i = messages.indexOfFirst { it.clientMsgId == m.clientMsgId }
        if (i >= 0) messages[i] = m else messages.add(m)
    }

    suspend fun markRead() {
        val id = conversationId ?: return
        try {
            im.markRead(id)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
        }
    }

    /** 发送类操作：send* 不因网络失败抛错，失败时返回 status == FAILED 的消息，点它重发。 */
    fun send(what: String, block: suspend () -> ImMessage) {
        model.launch {
            try {
                upsert(block())
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                model.error = "$what：$e"
            }
        }
    }

    LaunchedEffect(im, peerId) {
        // 先开始收集再拉历史，中间到的消息不会漏（按 clientMsgId 去重）。
        launch(start = CoroutineStart.UNDISPATCHED) {
            im.newMessageFlow.collect { m ->
                if (belongs(m)) {
                    upsert(m)
                    markRead()
                }
            }
        }
        launch(start = CoroutineStart.UNDISPATCHED) {
            im.messageUpdatedFlow.collect { if (belongs(it)) upsert(it) }
        }
        try {
            if (conversationId == null) conversationId = im.conversationWith(peerId)?.id
            val id = conversationId
            val loaded = if (id != null) im.messages(id) else im.pendingTo(peerId)
            val arrived = messages.filter { e -> loaded.none { it.clientMsgId == e.clientMsgId } }
            messages.clear()
            messages.addAll(loaded + arrived)
            markRead()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            model.error = "加载消息失败：$e"
        }
    }

    LaunchedEffect(messages.lastOrNull()?.clientMsgId) {
        if (messages.isNotEmpty()) listState.animateScrollToItem(messages.size - 1)
    }

    // 系统图片选择器（Android 13+ 是照片选择器，更早的系统回落到文档选择器），不需要存储权限。
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        send("发送图片失败") {
            val bytes = withContext(Dispatchers.IO) { readAsJpeg(context, uri) }
                ?: throw IllegalArgumentException("读不出这张图片")
            im.sendImage(to = peerId, bytes = bytes, filename = "image.jpg")
        }
    }

    fun sendText() {
        val text = draft.trim()
        if (text.isEmpty()) return
        draft = ""
        send("发送失败") { im.sendText(to = peerId, text = text) }
    }

    val conv = model.conversation(conversationId)
    val canRecall = (model.features?.recallMinutes ?: 0) > 0

    Scaffold(
        topBar = {
            Column {
                TopAppBar(
                    title = { Text(title) },
                    navigationIcon = { TextButton(onClick = onBack) { Text("返回") } },
                )
                ConnectionBar(model.connection)
                HorizontalDivider()
            }
        },
    ) { inner ->
        Column(Modifier.fillMaxSize().padding(inner).imePadding()) {
            LazyColumn(
                state = listState,
                modifier = Modifier.weight(1f).fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(10.dp),
                contentPadding = PaddingValues(12.dp),
            ) {
                itemsIndexed(messages, key = { _, m -> m.clientMsgId }) { _, m ->
                    MessageRow(
                        im = im,
                        message = m,
                        peerReadSeq = conv?.peerReadSeq,
                        canRecall = canRecall,
                        onRecall = {
                            // 撤回成功后经 messageUpdatedFlow 回来，这里不用手动改列表。
                            model.launch {
                                try {
                                    im.recall(m)
                                } catch (e: CancellationException) {
                                    throw e
                                } catch (e: Exception) {
                                    model.error = "撤回失败：$e"
                                }
                            }
                        },
                        onResend = { if (m.status == ImMessageStatus.FAILED) send("重发失败") { im.resend(m) } },
                    )
                }
            }
            HorizontalDivider()
            Row(
                Modifier.fillMaxWidth().padding(8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                TextButton(onClick = {
                    picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                }) { Text("图片") }
                OutlinedTextField(
                    value = draft,
                    onValueChange = { draft = it },
                    placeholder = { Text("说点什么") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                    keyboardActions = KeyboardActions(onSend = { sendText() }),
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = { sendText() }, enabled = draft.isNotBlank()) { Text("发送") }
            }
        }
    }
}

@Composable
private fun MessageRow(
    im: GuokitIM,
    message: ImMessage,
    peerReadSeq: Long?,
    canRecall: Boolean,
    onRecall: () -> Unit,
    onResend: () -> Unit,
) {
    if (message.isRecalled) {
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            Text(
                if (message.isSelf) "你撤回了一条消息" else "对方撤回了一条消息",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        return
    }
    var menu by remember { mutableStateOf(false) }
    val recallable = message.isSelf && message.id != null && canRecall
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
        if (message.isSelf) {
            Spacer(Modifier.weight(1f))
            MessageStatus(message, peerReadSeq, onResend)
            Spacer(Modifier.width(6.dp))
        }
        Box {
            Box(Modifier.combinedClickable(onClick = {}, onLongClick = { if (recallable) menu = true })) {
                Bubble(im, message)
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text("撤回", color = Color.Red) }, onClick = {
                    menu = false
                    onRecall()
                })
            }
        }
        if (!message.isSelf) Spacer(Modifier.weight(1f))
    }
}

@Composable
private fun Bubble(im: GuokitIM, message: ImMessage) {
    when (message.type) {
        "text" -> Text(
            message.content["text"] as? String ?: "",
            color = if (message.isSelf) Color.White else MaterialTheme.colorScheme.onSurface,
            modifier = Modifier
                .widthIn(max = 260.dp)
                .background(
                    if (message.isSelf) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceVariant,
                    RoundedCornerShape(12.dp),
                )
                .padding(10.dp),
        )
        "image" -> ImageBubble(im, message)
        else -> Text(
            "[${message.type}] 示例暂不支持显示",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

@Composable
private fun MessageStatus(message: ImMessage, peerReadSeq: Long?, onResend: () -> Unit) {
    when (message.status) {
        ImMessageStatus.SENDING -> CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 2.dp)
        ImMessageStatus.FAILED -> Box(
            Modifier
                .size(20.dp)
                .background(Color.Red, CircleShape)
                .clickable(onClickLabel = "发送失败，点按重发", onClick = onResend),
            contentAlignment = Alignment.Center,
        ) { Text("!", color = Color.White, style = MaterialTheme.typography.labelMedium) }
        ImMessageStatus.REJECTED -> Text("被拒收", style = MaterialTheme.typography.labelSmall, color = Color.Red)
        ImMessageStatus.SENT -> {
            val seq = message.seq
            if (peerReadSeq != null && seq != null) {
                Text(
                    if (seq <= peerReadSeq) "已读" else "未读",
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

/** 图片：服务端给的地址会过期，统一经 `imageUrl` 取（过期时 SDK 自动续期）；本机发出且有本地文件的优先读本地。 */
@Composable
private fun ImageBubble(im: GuokitIM, message: ImMessage) {
    val key = message.id?.toString() ?: message.clientMsgId
    var bitmap by remember(key) { mutableStateOf(imageCache.get(key)) }
    LaunchedEffect(key, message.localPath) {
        if (bitmap != null) return@LaunchedEffect
        val bmp = try {
            loadImage(im, message)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            null
        }
        if (bmp != null) {
            imageCache.put(key, bmp)
            bitmap = bmp
        }
    }
    // 固定尺寸：图片加载完不改行高，否则已滚到底的列表会被顶上去。
    Box(
        Modifier
            .size(140.dp)
            .clip(RoundedCornerShape(8.dp))
            .background(MaterialTheme.colorScheme.surfaceVariant),
        contentAlignment = Alignment.Center,
    ) {
        val b = bitmap
        if (b != null) {
            Image(b, contentDescription = "图片", contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize())
        } else {
            CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
        }
    }
}

private val imageCache = LruCache<String, ImageBitmap>(64)
private val imageClient by lazy { OkHttpClient() }

private suspend fun loadImage(im: GuokitIM, message: ImMessage): ImageBitmap? {
    message.localPath?.let { path ->
        withContext(Dispatchers.IO) { decodeScaled { BitmapFactory.decodeFile(path, it) } }?.let { return it.asImageBitmap() }
    }
    val raw = im.imageUrl(message) ?: return null
    // 服务端可能给相对路径，按 IM 地址补全。
    val url = im.config.baseUrl.toHttpUrlOrNull()?.resolve(raw) ?: return null
    val bytes = withContext(Dispatchers.IO) {
        imageClient.newCall(Request.Builder().url(url).build()).execute().use { if (it.isSuccessful) it.body?.bytes() else null }
    } ?: return null
    return withContext(Dispatchers.Default) {
        decodeScaled { BitmapFactory.decodeByteArray(bytes, 0, bytes.size, it) }
    }?.asImageBitmap()
}

/** 先读尺寸再按 [maxSide] 降采样解码，避免大图撑爆内存。 */
private fun decodeScaled(maxSide: Int = 1024, decode: (BitmapFactory.Options) -> Bitmap?): Bitmap? {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    decode(bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    var sample = 1
    while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maxSide) sample *= 2
    return decode(BitmapFactory.Options().apply { inSampleSize = sample })
}

/** 读出选中的图片并转成 JPEG（与 iOS 示例一样质量 0.8）；长边超过 2560 先降采样。读不出返回 null。 */
private fun readAsJpeg(context: Context, uri: Uri): ByteArray? {
    val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: return null
    val bmp = decodeScaled(2560) { BitmapFactory.decodeByteArray(bytes, 0, bytes.size, it) } ?: return null
    return ByteArrayOutputStream().use { out ->
        bmp.compress(Bitmap.CompressFormat.JPEG, 80, out)
        out.toByteArray()
    }
}
