package com.guokit.im.server;

import java.util.ArrayList;
import java.util.List;

/** 建群结果。 */
@Model
public final class CreateGroupResult {
    private Group group;
    private List<GroupSkipped> skipped = new ArrayList<>();

    /** 群资料 */
    public Group getGroup() {
        return group;
    }

    /** 首批成员里被跳过的 */
    public List<GroupSkipped> getSkipped() {
        return skipped;
    }
}
