package com.guokit.im.server;

/** setServiceStatus 的结果。 */
@Model
public final class ServiceStatus {
    private String serviceId;
    private int status;

    /** 主体标识 */
    public String getServiceId() {
        return serviceId;
    }

    /** 1 启用，0 停用 */
    public int getStatus() {
        return status;
    }
}
