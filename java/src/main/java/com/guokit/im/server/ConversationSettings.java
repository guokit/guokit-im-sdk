package com.guokit.im.server;

/** 某用户在某会话里的设置（只属于本人）。 */
@Model
public final class ConversationSettings {
    private long conversationId;
    private String peerUserId;
    private String groupId;
    private boolean pinned;
    private String pinnedAt;
    private boolean muted;
    private long clearSeq;
    private long unread;
    private boolean visible;

    /** 会话 id */
    public long getConversationId() {
        return conversationId;
    }

    /** 对方 user_id；客服会话为 @cs 或 @cs:主体标识，群会话为空串 */
    public String getPeerUserId() {
        return peerUserId;
    }

    /** 群号，只有群会话有，其余为 null */
    public String getGroupId() {
        return groupId;
    }

    /** 是否置顶 */
    public boolean isPinned() {
        return pinned;
    }

    /** 置顶时间，未置顶为 null */
    public String getPinnedAt() {
        return pinnedAt;
    }

    /** 免打扰 */
    public boolean isMuted() {
        return muted;
    }

    /** 清空到的序号，seq 不超过它的消息本人看不到 */
    public long getClearSeq() {
        return clearSeq;
    }

    /** 未读数 */
    public long getUnread() {
        return unread;
    }

    /** 是否出现在本人会话列表里（删除后为 false，有新消息时恢复） */
    public boolean isVisible() {
        return visible;
    }
}
