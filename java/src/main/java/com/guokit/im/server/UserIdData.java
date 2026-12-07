package com.guokit.im.server;

/** 只带 user_id 的结果（upsertUser、kick）。 */
@Model
public final class UserIdData {
    private String userId;

    /** 用户 user_id */
    public String getUserId() {
        return userId;
    }
}
