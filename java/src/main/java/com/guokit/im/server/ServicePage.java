package com.guokit.im.server;

import java.util.ArrayList;
import java.util.List;

/** 主体列表一页。 */
@Model
public final class ServicePage {
    private List<ServiceItem> items = new ArrayList<>();
    private String nextCursor;

    /** 本页 */
    public List<ServiceItem> getItems() {
        return items;
    }

    /** 下一页游标，空串即没有下一页 */
    public String getNextCursor() {
        return nextCursor;
    }
}
