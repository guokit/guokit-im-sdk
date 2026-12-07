package com.guokit.im.server;

/** upsertService 的结果。 */
@Model
public final class ServiceRef {
    private String serviceId;
    private String userId;

    /** 主体标识 */
    public String getServiceId() {
        return serviceId;
    }

    /** 用户给它发消息用的 @cs:主体标识 */
    public String getUserId() {
        return userId;
    }
}
