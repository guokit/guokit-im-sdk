package com.guokit.im.server;

import java.util.ArrayList;
import java.util.List;

/** 拉人进群的结果。 */
@Model
public final class AddGroupMembersResult {
    private List<String> added = new ArrayList<>();
    private List<GroupSkipped> skipped = new ArrayList<>();

    /** 加进来的 user_id */
    public List<String> getAdded() {
        return added;
    }

    /** 被跳过的 */
    public List<GroupSkipped> getSkipped() {
        return skipped;
    }
}
