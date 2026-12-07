package com.guokit.im.server;

/** setUserStatus 的结果。 */
@Model
public final class UserStatus {
    private String userId;
    private int status;

    /** 用户 user_id */
    public String getUserId() {
        return userId;
    }

    /** 0 封禁，1 正常 */
    public int getStatus() {
        return status;
    }
}
