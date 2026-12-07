package com.guokit.im.server;

/** importFriends 的一对，双向建立。 */
public final class FriendPair {
    final String userId;
    final String friendId;

    public FriendPair(String userId, String friendId) {
        this.userId = userId;
        this.friendId = friendId;
    }
}
