package com.guokit.im.server;

/** 未结束的接待。 */
@Model
public final class ServiceSession {
    private long sessionId;
    private String userId;
    private String status;
    private String agentExternalId;
    private boolean agentOnline;
    private long unread;
    private String queuedAt;
    private String lastMsgAt;

    /** 接待 id */
    public long getSessionId() {
        return sessionId;
    }

    /** 用户 user_id */
    public String getUserId() {
        return userId;
    }

    /** queued 排队中 / bot 机器人接待中 / active 人工接待中 */
    public String getStatus() {
        return status;
    }

    /** 接待坐席的员工标识，没有为空串 */
    public String getAgentExternalId() {
        return agentExternalId;
    }

    /** 接待坐席是否在线 */
    public boolean isAgentOnline() {
        return agentOnline;
    }

    /** 坐席未读数 */
    public long getUnread() {
        return unread;
    }

    /** 进队时间，Y-m-d H:i:s（东八区） */
    public String getQueuedAt() {
        return queuedAt;
    }

    /** 最近一条消息时间，可为 null */
    public String getLastMsgAt() {
        return lastMsgAt;
    }
}
