package com.guokit.im.server;

/** importUsers 的一项。 */
public final class UserInput {
    final String userId;
    final String nickname;
    final String avatarUrl;
    final String searchKey;

    public UserInput(String userId, String nickname, String avatarUrl) {
        this(userId, nickname, avatarUrl, null);
    }

    /** @param searchKey 搜索号：null 不改、空串清掉；任一项被占用整批回滚并抛 IM_SEARCH_KEY_TAKEN */
    public UserInput(String userId, String nickname, String avatarUrl, String searchKey) {
        this.userId = userId;
        this.nickname = nickname;
        this.avatarUrl = avatarUrl;
        this.searchKey = searchKey;
    }
}
