package com.guokit.im.server;

/** 拉人时被跳过的人。 */
@Model
public final class GroupSkipped {
    private String userId;
    private String reason;

    /** user_id */
    public String getUserId() {
        return userId;
    }

    /** not_found / disabled / blocked / not_friend，将来可能增加 */
    public String getReason() {
        return reason;
    }
}
