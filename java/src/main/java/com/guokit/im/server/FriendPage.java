package com.guokit.im.server;

import java.util.ArrayList;
import java.util.List;

/** 好友列表一页，按 user_id 升序。 */
@Model
public final class FriendPage {
    private List<FriendItem> items = new ArrayList<>();
    private String nextCursor;

    /** 本页 */
    public List<FriendItem> getItems() {
        return items;
    }

    /** 下一页游标，空串即没有下一页 */
    public String getNextCursor() {
        return nextCursor;
    }
}
