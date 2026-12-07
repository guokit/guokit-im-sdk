package com.guokit.im.server;

/** 坐席整份替换改了几个。 */
@Model
public final class ReplaceAgentsResult {
    private int added;
    private int updated;
    private int removed;

    /** 补上的 */
    public int getAdded() {
        return added;
    }

    /** 改了的 */
    public int getUpdated() {
        return updated;
    }

    /** 移除的 */
    public int getRemoved() {
        return removed;
    }
}
