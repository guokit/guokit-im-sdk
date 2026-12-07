package com.guokit.im.server;

import java.util.ArrayList;
import java.util.List;

/** 导出消息一页，按 id 升序。 */
@Model
public final class ExportMessagePage {
    private List<ExportedMessage> items = new ArrayList<>();
    private String nextCursor;

    /** 本页 */
    public List<ExportedMessage> getItems() {
        return items;
    }

    /** 下一页游标，空串即没有下一页 */
    public String getNextCursor() {
        return nextCursor;
    }
}
