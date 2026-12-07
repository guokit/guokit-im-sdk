package com.guokit.im.server;

import java.util.ArrayList;
import java.util.List;

/** 用户个人数据导出：资料、全部会话、黑名单、好友、好友分组、发出的好友申请与登记过的设备。 */
@Model
public final class UserExport {
    private User user;
    private List<Conversation> conversations = new ArrayList<>();
    private List<Block> blocks = new ArrayList<>();
    private List<Friend> friends = new ArrayList<>();
    private List<FriendGroup> friendGroups = new ArrayList<>();
    private List<FriendRequest> friendRequests = new ArrayList<>();
    private List<Device> devices = new ArrayList<>();

    /** 资料 */
    public User getUser() {
        return user;
    }

    /** 全部会话（含本人删除的） */
    public List<Conversation> getConversations() {
        return conversations;
    }

    /** 黑名单 */
    public List<Block> getBlocks() {
        return blocks;
    }

    /** 好友（含备注与分组） */
    public List<Friend> getFriends() {
        return friends;
    }

    /** 好友分组 */
    public List<FriendGroup> getFriendGroups() {
        return friendGroups;
    }

    /** 他发出的好友申请 */
    public List<FriendRequest> getFriendRequests() {
        return friendRequests;
    }

    /** 登记过的设备 */
    public List<Device> getDevices() {
        return devices;
    }

    /** 资料。 */
    @Model
    public static final class User {
        private String userId;
        private String nickname;
        private String avatarUrl;
        private int status;
        private String createdAt;

        /** user_id */
        public String getUserId() {
            return userId;
        }

        /** 昵称 */
        public String getNickname() {
            return nickname;
        }

        /** 头像 */
        public String getAvatarUrl() {
            return avatarUrl;
        }

        /** 0 封禁，1 正常 */
        public int getStatus() {
            return status;
        }

        /** 导入时间，Y-m-d H:i:s（东八区） */
        public String getCreatedAt() {
            return createdAt;
        }
    }

    /** 会话一项。 */
    @Model
    public static final class Conversation {
        private long conversationId;
        private String type;
        private String peerUserId;
        private String lastMsgAt;
        private boolean pinned;
        private boolean muted;
        private boolean visible;
        private String groupId;
        private String groupName;
        private Integer role;
        private Boolean quit;

        /** 会话 id */
        public long getConversationId() {
            return conversationId;
        }

        /** c2c / service / group */
        public String getType() {
            return type;
        }

        /** 对方 user_id，群会话为空串 */
        public String getPeerUserId() {
            return peerUserId;
        }

        /** 最后一条消息时间，可为 null */
        public String getLastMsgAt() {
            return lastMsgAt;
        }

        /** 是否置顶 */
        public boolean isPinned() {
            return pinned;
        }

        /** 免打扰 */
        public boolean isMuted() {
            return muted;
        }

        /** false 表示本人已删除该会话 */
        public boolean isVisible() {
            return visible;
        }

        /** 群号，只有群会话有 */
        public String getGroupId() {
            return groupId;
        }

        /** 群名，只有群会话有 */
        public String getGroupName() {
            return groupName;
        }

        /** 本人在群里的角色，只有群会话有 */
        public Integer getRole() {
            return role;
        }

        /** 是否已退群，只有群会话有 */
        public Boolean getQuit() {
            return quit;
        }
    }

    /** 黑名单一项（导出只带 user_id 与时间）。 */
    @Model
    public static final class Block {
        private String userId;
        private String createdAt;

        /** 被拉黑方 user_id */
        public String getUserId() {
            return userId;
        }

        /** 拉黑时间，Y-m-d H:i:s（东八区） */
        public String getCreatedAt() {
            return createdAt;
        }
    }

    /** 好友一项。 */
    @Model
    public static final class Friend {
        private String userId;
        private String remark;
        private List<Long> groupIds = new ArrayList<>();
        private String source;
        private String createdAt;

        /** 好友 user_id */
        public String getUserId() {
            return userId;
        }

        /** 备注 */
        public String getRemark() {
            return remark;
        }

        /** 分组 id */
        public List<Long> getGroupIds() {
            return groupIds;
        }

        /** request / server */
        public String getSource() {
            return source;
        }

        /** 成为好友的时间，Y-m-d H:i:s（东八区） */
        public String getCreatedAt() {
            return createdAt;
        }
    }

    /** 好友分组。 */
    @Model
    public static final class FriendGroup {
        private long id;
        private String name;
        private int sort;
        private String createdAt;

        /** 分组 id */
        public long getId() {
            return id;
        }

        /** 分组名 */
        public String getName() {
            return name;
        }

        /** 排序 */
        public int getSort() {
            return sort;
        }

        /** 创建时间，Y-m-d H:i:s（东八区） */
        public String getCreatedAt() {
            return createdAt;
        }
    }

    /** 发出的好友申请。 */
    @Model
    public static final class FriendRequest {
        private String userId;
        private String message;
        private String source;
        private String referrerUserId;
        private String status;
        private String createdAt;
        private String updatedAt;

        /** 被申请人 */
        public String getUserId() {
            return userId;
        }

        /** 附言 */
        public String getMessage() {
            return message;
        }

        /** 空串 未标注 / card 通过名片 */
        public String getSource() {
            return source;
        }

        /** 推荐人，没有为空串 */
        public String getReferrerUserId() {
            return referrerUserId;
        }

        /** pending / accepted / rejected / expired */
        public String getStatus() {
            return status;
        }

        /** 申请时间，Y-m-d H:i:s（东八区） */
        public String getCreatedAt() {
            return createdAt;
        }

        /** 更新时间，Y-m-d H:i:s（东八区） */
        public String getUpdatedAt() {
            return updatedAt;
        }
    }

    /** 登记过的设备。 */
    @Model
    public static final class Device {
        private String platform;
        private String deviceId;
        private String appVersion;
        private String lastSeenAt;
        private String createdAt;

        /** android / ios */
        public String getPlatform() {
            return platform;
        }

        /** 设备标识 */
        public String getDeviceId() {
            return deviceId;
        }

        /** App 版本 */
        public String getAppVersion() {
            return appVersion;
        }

        /** 最后登记时间，Y-m-d H:i:s（东八区） */
        public String getLastSeenAt() {
            return lastSeenAt;
        }

        /** 首次登记时间，Y-m-d H:i:s（东八区） */
        public String getCreatedAt() {
            return createdAt;
        }
    }
}
