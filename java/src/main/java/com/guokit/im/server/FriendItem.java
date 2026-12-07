package com.guokit.im.server;

import java.util.ArrayList;
import java.util.List;

/** 好友一项（本人一侧）。 */
@Model
public final class FriendItem {
    private String userId;
    private String nickname;
    private String avatarUrl;
    private String remark;
    private List<Long> groupIds = new ArrayList<>();
    private boolean mutual;
    private String createdAt;

    /** 好友 user_id */
    public String getUserId() {
        return userId;
    }

    /** 好友昵称 */
    public String getNickname() {
        return nickname;
    }

    /** 好友头像 */
    public String getAvatarUrl() {
        return avatarUrl;
    }

    /** 本人给他的备注名，没设为空串 */
    public String getRemark() {
        return remark;
    }

    /** 本人分组 id，未分组为空列表 */
    public List<Long> getGroupIds() {
        return groupIds;
    }

    /** 对方是否也把我当好友 */
    public boolean isMutual() {
        return mutual;
    }

    /** 成为好友的时间，Y-m-d H:i:s（东八区） */
    public String getCreatedAt() {
        return createdAt;
    }
}
