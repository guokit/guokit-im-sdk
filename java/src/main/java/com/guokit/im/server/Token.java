package com.guokit.im.server;

/** 用户令牌。 */
@Model
public final class Token {
    private String token;
    private String expiresAt;

    /** 令牌，交给客户端 SDK 登录 */
    public String getToken() {
        return token;
    }

    /** 过期时间，Y-m-d H:i:s（东八区） */
    public String getExpiresAt() {
        return expiresAt;
    }
}
