package com.guokit.im.server;

/** replaceServiceAgents / importServices 的一名坐席。 */
public final class ServiceAgentInput {
    final String externalId;
    final String nickname;
    final Integer maxConcurrent;

    public ServiceAgentInput(String externalId, String nickname) {
        this(externalId, nickname, null);
    }

    /** @param maxConcurrent 同时接待上限，null 用默认 */
    public ServiceAgentInput(String externalId, String nickname, Integer maxConcurrent) {
        this.externalId = externalId;
        this.nickname = nickname;
        this.maxConcurrent = maxConcurrent;
    }
}
