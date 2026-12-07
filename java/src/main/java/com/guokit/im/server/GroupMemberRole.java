package com.guokit.im.server;

/** setGroupMember 的结果。 */
@Model
public final class GroupMemberRole {
    private String userId;
    private int role;
    private String muteUntil;

    /** user_id */
    public String getUserId() {
        return userId;
    }

    /** 0 成员 / 1 管理员 / 2 群主 */
    public int getRole() {
        return role;
    }

    /** 禁言到，没禁言为 null */
    public String getMuteUntil() {
        return muteUntil;
    }
}
