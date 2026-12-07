package com.guokit.im.server;

/** 批量导入的结果。 */
@Model
public final class CountResult {
    private int count;

    /** 本次处理的条数 */
    public int getCount() {
        return count;
    }
}
