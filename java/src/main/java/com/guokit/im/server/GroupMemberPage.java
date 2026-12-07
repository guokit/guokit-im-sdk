package com.guokit.im.server;

import java.util.ArrayList;
import java.util.List;

/** 群成员一页，按进群先后。 */
@Model
public final class GroupMemberPage {
    private List<GroupMember> items = new ArrayList<>();
    private String nextCursor;

    /** 本页 */
    public List<GroupMember> getItems() {
        return items;
    }

    /** 下一页游标，空串即没有下一页 */
    public String getNextCursor() {
        return nextCursor;
    }
}
