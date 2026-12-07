package com.guokit.im.server;

/** 黑名单一项。 */
@Model
public final class BlockItem {
    private String userId;
    private String nickname;
    private String avatarUrl;
    private String createdAt;

    /** 被拉黑方 user_id */
    public String getUserId() {
        return userId;
    }

    /** 昵称；被拉黑方不在 IM 用户里时为空串 */
    public String getNickname() {
        return nickname;
    }

    /** 头像；同上为空串 */
    public String getAvatarUrl() {
        return avatarUrl;
    }

    /** 拉黑时间，Y-m-d H:i:s（东八区） */
    public String getCreatedAt() {
        return createdAt;
    }
}
