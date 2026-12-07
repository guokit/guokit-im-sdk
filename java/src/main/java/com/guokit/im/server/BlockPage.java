package com.guokit.im.server;

import java.util.ArrayList;
import java.util.List;

/** 黑名单一页，按拉黑时间倒序。 */
@Model
public final class BlockPage {
    private List<BlockItem> items = new ArrayList<>();
    private boolean hasMore;

    /** 本页 */
    public List<BlockItem> getItems() {
        return items;
    }

    /** 是否还有下一页 */
    public boolean isHasMore() {
        return hasMore;
    }
}
