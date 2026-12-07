package com.guokit.im.server;

import com.fasterxml.jackson.annotation.JsonInclude;

/**
 * 客服主体设置，既是 upsertService / importServices 的入参，也是 serviceSummary 的返回。
 * 每项都可选：null 的不发，用站点设置；文案给空串是不发这条提示。
 */
@Model
@JsonInclude(JsonInclude.Include.NON_NULL)
public final class ServiceSettings {
    private String welcomeText;
    private String queueText;
    private String offlineText;
    private String timeoutText;
    private String transferText;
    private Integer timeoutMinutes;
    private Boolean ratingEnabled;
    private Boolean visitorEnabled;

    /** 欢迎语 */
    public String getWelcomeText() {
        return welcomeText;
    }

    public ServiceSettings setWelcomeText(String welcomeText) {
        this.welcomeText = welcomeText;
        return this;
    }

    /** 排队提示 */
    public String getQueueText() {
        return queueText;
    }

    public ServiceSettings setQueueText(String queueText) {
        this.queueText = queueText;
        return this;
    }

    /** 没有坐席在线时的提示 */
    public String getOfflineText() {
        return offlineText;
    }

    public ServiceSettings setOfflineText(String offlineText) {
        this.offlineText = offlineText;
        return this;
    }

    /** 超时结束提示（服务端 ≥ v1.21.0） */
    public String getTimeoutText() {
        return timeoutText;
    }

    public ServiceSettings setTimeoutText(String timeoutText) {
        this.timeoutText = timeoutText;
        return this;
    }

    /** 转接提示（服务端 ≥ v1.21.0） */
    public String getTransferText() {
        return transferText;
    }

    public ServiceSettings setTransferText(String transferText) {
        this.transferText = transferText;
        return this;
    }

    /** 用户多少分钟不说话自动结束接待 */
    public Integer getTimeoutMinutes() {
        return timeoutMinutes;
    }

    public ServiceSettings setTimeoutMinutes(Integer timeoutMinutes) {
        this.timeoutMinutes = timeoutMinutes;
        return this;
    }

    /** 结束后请用户评价 */
    public Boolean getRatingEnabled() {
        return ratingEnabled;
    }

    public ServiceSettings setRatingEnabled(Boolean ratingEnabled) {
        this.ratingEnabled = ratingEnabled;
        return this;
    }

    /** 允许没登录的网页访客咨询，默认不允许 */
    public Boolean getVisitorEnabled() {
        return visitorEnabled;
    }

    public ServiceSettings setVisitorEnabled(Boolean visitorEnabled) {
        this.visitorEnabled = visitorEnabled;
        return this;
    }
}
