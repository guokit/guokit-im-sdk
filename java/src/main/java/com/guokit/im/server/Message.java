package com.guokit.im.server;

import java.util.LinkedHashMap;
import java.util.Map;

/** 消息。 */
@Model
public class Message {
    private long id;
    private long conversationId;
    private long seq;
    private long cseq;
    private String from;
    private String groupId;
    private String type;
    private Map<String, Object> content = new LinkedHashMap<>();
    private String clientMsgId;
    private String senderRole;
    private String createdAt;

    /** 消息 id */
    public long getId() {
        return id;
    }

    /** 会话 id */
    public long getConversationId() {
        return conversationId;
    }

    /** 会话内序号，从 1 开始连续递增 */
    public long getSeq() {
        return seq;
    }

    /** 计数序号，只用来算未读；老服务端没有这个字段时为 0 */
    public long getCseq() {
        return cseq;
    }

    /** 发送者 user_id；客服为 @cs 或 @cs:主体标识，群里系统身份为 @system */
    public String getFrom() {
        return from;
    }

    /** 群号，只有群消息有，其余为 null */
    public String getGroupId() {
        return groupId;
    }

    /** text / image / voice / file / video / location / user_card / custom / recalled / group_tip，将来可能增加 */
    public String getType() {
        return type;
    }

    /** 消息内容，按 type 不同形状不同，保持通用 JSON */
    public Map<String, Object> getContent() {
        return content;
    }

    /** 发送方给的去重 id */
    public String getClientMsgId() {
        return clientMsgId;
    }

    /** agent / bot / system，只有客服消息与群里 @system 的消息有，其余为 null */
    public String getSenderRole() {
        return senderRole;
    }

    /** 发送时间，Y-m-d H:i:s（东八区） */
    public String getCreatedAt() {
        return createdAt;
    }
}
