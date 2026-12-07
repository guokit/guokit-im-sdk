package com.guokit.im.server;

import java.util.List;

/** importServices 的一个主体。可选项用 setter 设，null 的不发。 */
public final class ServiceInput {
    final String serviceId;
    final String name;
    String avatarUrl;
    ServiceSettings settings;
    List<ServiceAgentInput> agents;

    public ServiceInput(String serviceId, String name) {
        this.serviceId = serviceId;
        this.name = name;
    }

    public ServiceInput setAvatarUrl(String avatarUrl) {
        this.avatarUrl = avatarUrl;
        return this;
    }

    /** 主体设置，整个替换；null 不改。 */
    public ServiceInput setSettings(ServiceSettings settings) {
        this.settings = settings;
        return this;
    }

    /** 该主体的坐席（建或改，不移除名单外的）。 */
    public ServiceInput setAgents(List<ServiceAgentInput> agents) {
        this.agents = agents;
        return this;
    }
}
