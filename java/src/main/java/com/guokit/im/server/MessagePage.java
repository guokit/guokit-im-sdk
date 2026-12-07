package com.guokit.im.server;

import java.util.ArrayList;
import java.util.List;

/** 消息一页，一律按 seq 升序。 */
@Model
public final class MessagePage {
    private List<Message> items = new ArrayList<>();
    private boolean hasMore;

    /** 本页 */
    public List<Message> getItems() {
        return items;
    }

    /** 查询方向上是否还有更多 */
    public boolean isHasMore() {
        return hasMore;
    }
}
