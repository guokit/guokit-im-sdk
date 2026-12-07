package com.guokit.im.server;

/** 批量导入主体的结果。 */
@Model
public final class ImportServicesResult {
    private int services;
    private int agents;

    /** 主体数 */
    public int getServices() {
        return services;
    }

    /** 坐席合计 */
    public int getAgents() {
        return agents;
    }
}
