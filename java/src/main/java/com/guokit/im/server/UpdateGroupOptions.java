package com.guokit.im.server;

/** updateGroup 要改的字段：只改设了的（null 的不发），至少一项。 */
public final class UpdateGroupOptions {
    String name;
    String avatarUrl;
    String notice;
    Boolean muteAll;
    Boolean inviteAdminOnly;

    public UpdateGroupOptions setName(String name) {
        this.name = name;
        return this;
    }

    public UpdateGroupOptions setAvatarUrl(String avatarUrl) {
        this.avatarUrl = avatarUrl;
        return this;
    }

    /** 群公告，空串清掉。 */
    public UpdateGroupOptions setNotice(String notice) {
        this.notice = notice;
        return this;
    }

    /** 全员禁言。 */
    public UpdateGroupOptions setMuteAll(Boolean muteAll) {
        this.muteAll = muteAll;
        return this;
    }

    /** 只有群主和管理员能拉人。 */
    public UpdateGroupOptions setInviteAdminOnly(Boolean inviteAdminOnly) {
        this.inviteAdminOnly = inviteAdminOnly;
        return this;
    }
}
