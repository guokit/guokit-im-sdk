package com.guokit.im.server;

import java.util.ArrayList;
import java.util.List;

/** 用户所在的群一页。 */
@Model
public final class GroupPage {
    private List<Group> items = new ArrayList<>();
    private String nextCursor;

    /** 本页，每项带该用户的 role */
    public List<Group> getItems() {
        return items;
    }

    /** 下一页游标，空串即没有下一页 */
    public String getNextCursor() {
        return nextCursor;
    }
}
