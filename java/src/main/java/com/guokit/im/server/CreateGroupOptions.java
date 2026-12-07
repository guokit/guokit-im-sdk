package com.guokit.im.server;

import java.util.List;

/** createGroup 的可选项，null 的不发。 */
public final class CreateGroupOptions {
    String groupId;
    String name;
    String avatarUrl;
    List<String> members;

    /** 群号；不给生成 g+16 位随机，已占用抛 VALIDATION。 */
    public CreateGroupOptions setGroupId(String groupId) {
        this.groupId = groupId;
        return this;
    }

    public CreateGroupOptions setName(String name) {
        this.name = name;
        return this;
    }

    public CreateGroupOptions setAvatarUrl(String avatarUrl) {
        this.avatarUrl = avatarUrl;
        return this;
    }

    /** 首批成员，不含群主，最多 50 人。 */
    public CreateGroupOptions setMembers(List<String> members) {
        this.members = members;
        return this;
    }
}
