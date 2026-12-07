package com.guokit.im.server;

/** 导出的消息：撤回的保留原 type 与原文，另带撤回时间与撤回方。 */
@Model
public final class ExportedMessage extends Message {
    private String recalledAt;
    private String recalledBy;

    /** 撤回时间，没撤回为 null */
    public String getRecalledAt() {
        return recalledAt;
    }

    /** 撤回方，没撤回为空串 */
    public String getRecalledBy() {
        return recalledBy;
    }
}
