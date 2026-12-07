package com.guokit.im.server;

/** 群资料。 */
@Model
public final class Group {
    private String groupId;
    private long conversationId;
    private String name;
    private String avatarUrl;
    private String ownerId;
    private String notice;
    private String noticeBy;
    private String noticeAt;
    private boolean muteAll;
    private boolean inviteAdminOnly;
    private int memberCount;
    private boolean dismissed;
    private String createdAt;
    private int role;
    private boolean quit;

    /** 群号 */
    public String getGroupId() {
        return groupId;
    }

    /** 群会话 id */
    public long getConversationId() {
        return conversationId;
    }

    /** 群名 */
    public String getName() {
        return name;
    }

    /** 群头像 */
    public String getAvatarUrl() {
        return avatarUrl;
    }

    /** 群主 user_id */
    public String getOwnerId() {
        return ownerId;
    }

    /** 群公告，没有为空串 */
    public String getNotice() {
        return notice;
    }

    /** 公告发布人，没有为空串 */
    public String getNoticeBy() {
        return noticeBy;
    }

    /** 公告时间，没有为 null */
    public String getNoticeAt() {
        return noticeAt;
    }

    /** 全员禁言 */
    public boolean isMuteAll() {
        return muteAll;
    }

    /** 只有群主和管理员能拉人 */
    public boolean isInviteAdminOnly() {
        return inviteAdminOnly;
    }

    /** 在群人数 */
    public int getMemberCount() {
        return memberCount;
    }

    /** 是否已解散 */
    public boolean isDismissed() {
        return dismissed;
    }

    /** 建群时间，Y-m-d H:i:s（东八区） */
    public String getCreatedAt() {
        return createdAt;
    }

    /** 角色（0 成员 / 1 管理员 / 2 群主）：createGroup 为群主 2，userGroups 为该用户的角色；其余接口为 0 */
    public int getRole() {
        return role;
    }

    /** 是否已退群：只有 createGroup 返回（恒为 false）；其余接口为 false */
    public boolean isQuit() {
        return quit;
    }
}
