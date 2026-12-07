package com.guokit.im.server;

/** 群成员。 */
@Model
public final class GroupMember {
    private String userId;
    private String nickname;
    private String avatarUrl;
    private int role;
    private String muteUntil;
    private String joinedAt;

    /** user_id */
    public String getUserId() {
        return userId;
    }

    /** 昵称 */
    public String getNickname() {
        return nickname;
    }

    /** 头像 */
    public String getAvatarUrl() {
        return avatarUrl;
    }

    /** 0 成员 / 1 管理员 / 2 群主 */
    public int getRole() {
        return role;
    }

    /** 禁言到，没禁言为 null */
    public String getMuteUntil() {
        return muteUntil;
    }

    /** 进群时间，Y-m-d H:i:s（东八区） */
    public String getJoinedAt() {
        return joinedAt;
    }
}
