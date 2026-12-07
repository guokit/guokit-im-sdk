package com.guokit.im.server;

/** 客服主体资料与此刻的接待情况。 */
@Model
public final class ServiceSummary {
    private String serviceId;
    private String userId;
    private String name;
    private String avatarUrl;
    private int status;
    private int blocked;
    private ServiceSettings settings;
    private int agents;
    private int agentsOnline;
    private int queueCount;

    /** 主体标识 */
    public String getServiceId() {
        return serviceId;
    }

    /** @cs:主体标识 */
    public String getUserId() {
        return userId;
    }

    /** 客服名称 */
    public String getName() {
        return name;
    }

    /** 头像 */
    public String getAvatarUrl() {
        return avatarUrl;
    }

    /** 你方的启停：1 启用，0 停用 */
    public int getStatus() {
        return status;
    }

    /** 平台停用为 1 */
    public int getBlocked() {
        return blocked;
    }

    /** 主体自己的设置，没设的字段为 null（用站点设置） */
    public ServiceSettings getSettings() {
        return settings;
    }

    /** 坐席数 */
    public int getAgents() {
        return agents;
    }

    /** 在线坐席数 */
    public int getAgentsOnline() {
        return agentsOnline;
    }

    /** 排队数 */
    public int getQueueCount() {
        return queueCount;
    }
}
