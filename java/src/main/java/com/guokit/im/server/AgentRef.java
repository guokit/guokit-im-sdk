package com.guokit.im.server;

/** 坐席标识。 */
@Model
public final class AgentRef {
    private String serviceId;
    private String externalId;
    private long agentId;

    /** 主体标识 */
    public String getServiceId() {
        return serviceId;
    }

    /** 员工标识 */
    public String getExternalId() {
        return externalId;
    }

    /** 坐席 id；removeServiceAgent 返回的为 0 */
    public long getAgentId() {
        return agentId;
    }
}
