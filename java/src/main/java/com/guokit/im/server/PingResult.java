package com.guokit.im.server;

/** 连通探针结果：API Key 所属应用。 */
@Model
public final class PingResult {
    private long appId;
    private String name;

    /** 应用 id */
    public long getAppId() {
        return appId;
    }

    /** 应用名 */
    public String getName() {
        return name;
    }
}
