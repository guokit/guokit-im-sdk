package com.guokit.im.server;

/** 主体列表一项。 */
@Model
public final class ServiceItem {
    private String serviceId;
    private String name;
    private int status;
    private int blocked;
    private String updatedAt;

    /** 主体标识 */
    public String getServiceId() {
        return serviceId;
    }

    /** 客服名称 */
    public String getName() {
        return name;
    }

    /** 1 启用，0 停用 */
    public int getStatus() {
        return status;
    }

    /** 平台停用为 1 */
    public int getBlocked() {
        return blocked;
    }

    /** 更新时间，Y-m-d H:i:s（东八区） */
    public String getUpdatedAt() {
        return updatedAt;
    }
}
