package com.guokit.im.server;

/** 在职坐席。 */
@Model
public final class ServiceAgent {
    private String externalId;
    private String nickname;
    private long agentId;
    private int maxConcurrent;
    private String status;
    private boolean connected;

    /** 员工标识 */
    public String getExternalId() {
        return externalId;
    }

    /** 昵称 */
    public String getNickname() {
        return nickname;
    }

    /** 坐席 id */
    public long getAgentId() {
        return agentId;
    }

    /** 同时接待上限 */
    public int getMaxConcurrent() {
        return maxConcurrent;
    }

    /** 接待状态：online / away / offline */
    public String getStatus() {
        return status;
    }

    /** 工作台是否连着 */
    public boolean isConnected() {
        return connected;
    }
}
