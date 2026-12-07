package com.guokit.im.server;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.DeserializationFeature;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ObjectNode;

import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * IM 服务端接口客户端（同步调用）。成功返回对应模型，失败抛 {@link ImException}。
 *
 * <pre>{@code
 * ImServerClient im = new ImServerClient("https://im.example.com", "imk_xxx").timeout(Duration.ofSeconds(3));
 * Token t = im.issueToken("u1");
 * }</pre>
 *
 * 配好之后可以多线程共用一个实例。
 */
public final class ImServerClient {
    static final String PREFIX = "/api/im/v1/server";
    static final String CS_PREFIX = "/api/imcs/v1/server";

    static final ObjectMapper MAPPER = new ObjectMapper()
            .configure(DeserializationFeature.FAIL_ON_UNKNOWN_PROPERTIES, false);

    private static final Duration DEFAULT_TIMEOUT = Duration.ofSeconds(5);

    private final String baseUrl;
    private final String apiKey;
    private Duration timeout = DEFAULT_TIMEOUT;
    private HttpClient http;

    /**
     * @param baseUrl IM 服务地址，如 {@code https://im.example.com}；可带子路径，末尾的 / 可有可无
     * @param apiKey  后台「应用」里生成的 API Key
     */
    public ImServerClient(String baseUrl, String apiKey) {
        String b = baseUrl;
        while (b.endsWith("/")) {
            b = b.substring(0, b.length() - 1);
        }
        this.baseUrl = b;
        this.apiKey = apiKey;
        this.http = newHttp(DEFAULT_TIMEOUT);
    }

    /** 连接与等响应的超时，默认 5 秒。超时抛 NETWORK。返回本实例，便于链式。 */
    public ImServerClient timeout(Duration timeout) {
        this.timeout = timeout;
        this.http = newHttp(timeout);
        return this;
    }

    private static HttpClient newHttp(Duration timeout) {
        return HttpClient.newBuilder()
                .version(HttpClient.Version.HTTP_1_1)
                .connectTimeout(timeout)
                .build();
    }

    // ---- 连通 ----

    /** 鉴权探针：返回 API Key 所属应用。 */
    public PingResult ping() {
        return send("GET", PREFIX, "/ping", null, null).as(PingResult.class);
    }

    // ---- 用户 ----

    /** 导入或更新单个用户（昵称、头像为空串）。 */
    public UserIdData upsertUser(String userId) {
        return upsertUser(userId, "", "", null);
    }

    /** 导入或更新单个用户（头像为空串）。 */
    public UserIdData upsertUser(String userId, String nickname) {
        return upsertUser(userId, nickname, "", null);
    }

    /** 导入或更新单个用户，不改搜索号。 */
    public UserIdData upsertUser(String userId, String nickname, String avatarUrl) {
        return upsertUser(userId, nickname, avatarUrl, null);
    }

    /**
     * 导入或更新单个用户。
     *
     * @param searchKey 搜索号（服务端 ≥ v1.30.0）：null 不改、空串清掉；已被别人占用抛 IM_SEARCH_KEY_TAKEN
     */
    public UserIdData upsertUser(String userId, String nickname, String avatarUrl, String searchKey) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("nickname", nickname);
        body.put("avatar_url", avatarUrl);
        if (searchKey != null) {
            body.put("search_key", searchKey);
        }
        return send("PUT", PREFIX, "/users/" + enc(userId), null, body).as(UserIdData.class);
    }

    /** 批量导入或更新用户，1–100 个；任一搜索号被占用整批回滚并抛 IM_SEARCH_KEY_TAKEN。 */
    public CountResult importUsers(List<UserInput> users) {
        ArrayList<Map<String, Object>> list = new ArrayList<>(users.size());
        for (UserInput u : users) {
            Map<String, Object> m = new LinkedHashMap<>();
            m.put("user_id", u.userId);
            m.put("nickname", u.nickname);
            m.put("avatar_url", u.avatarUrl);
            if (u.searchKey != null) {
                m.put("search_key", u.searchKey);
            }
            list.add(m);
        }
        return send("POST", PREFIX, "/users/batch", null, obj("users", list)).as(CountResult.class);
    }

    /**
     * 批量查询在线状态（1–100 个）。返回 user_id → 是否在线，按请求顺序、重复的 id 只出现一次。
     * 不存在、被封禁的用户为 false。这是在线状态的权威来源，user_state 回调只是提醒。
     */
    public LinkedHashMap<String, Boolean> onlineStatus(List<String> userIds) {
        Response r = send("POST", PREFIX, "/users/online", null, obj("user_ids", userIds));
        LinkedHashMap<String, Boolean> out = new LinkedHashMap<>();
        for (JsonNode item : r.data.path("items")) {
            out.put(item.path("user_id").asText(), item.path("online").asBoolean());
        }
        return out;
    }

    /** 签用户令牌，交给客户端 SDK 登录。 */
    public Token issueToken(String userId) {
        return send("POST", PREFIX, "/users/" + enc(userId) + "/token", null, null).as(Token.class);
    }

    /** @param status 0 封禁，1 正常 */
    public UserStatus setUserStatus(String userId, int status) {
        return send("PATCH", PREFIX, "/users/" + enc(userId), null, obj("status", status)).as(UserStatus.class);
    }

    /** 踢下线：断开该用户的全部连接。 */
    public UserIdData kick(String userId) {
        return send("POST", PREFIX, "/users/" + enc(userId) + "/kick", null, null).as(UserIdData.class);
    }

    /** 注销用户：立即执行、不可恢复，幂等。要导出请先调 exportUser / exportMessages。需服务端 ≥ v1.23.0 */
    public void deleteUser(String userId) {
        send("DELETE", PREFIX, "/users/" + enc(userId), null, null);
    }

    /** 导出用户资料、全部会话、黑名单、好友与设备。需服务端 ≥ v1.23.0 */
    public UserExport exportUser(String userId) {
        return send("GET", PREFIX, "/users/" + enc(userId) + "/export", null, null).as(UserExport.class);
    }

    /** 导出用户自己发出的消息第一页（每页 100 条）。 */
    public ExportMessagePage exportMessages(String userId) {
        return exportMessages(userId, null, 100);
    }

    /** 导出用户自己发出的消息一页（每页 100 条）；cursor 为 null 或空串取第一页。 */
    public ExportMessagePage exportMessages(String userId, String cursor) {
        return exportMessages(userId, cursor, 100);
    }

    /** 导出用户自己发出的消息一页；nextCursor 为空串即没有下一页。需服务端 ≥ v1.23.0 */
    public ExportMessagePage exportMessages(String userId, String cursor, int limit) {
        Map<String, String> q = new LinkedHashMap<>();
        q.put("limit", String.valueOf(limit));
        putCursor(q, cursor);
        return send("GET", PREFIX, "/users/" + enc(userId) + "/export/messages", q, null).as(ExportMessagePage.class);
    }

    // ---- 黑名单 ----

    public void block(String userId, String target) {
        send("PUT", PREFIX, blockPath(userId, target), null, null);
    }

    public void unblock(String userId, String target) {
        send("DELETE", PREFIX, blockPath(userId, target), null, null);
    }

    /** 黑名单第一页（50 条）。 */
    public BlockPage blocks(String userId) {
        return blocks(userId, 0, 50);
    }

    /** 黑名单一页，按拉黑时间倒序。 */
    public BlockPage blocks(String userId, int offset, int limit) {
        Map<String, String> q = new LinkedHashMap<>();
        q.put("offset", String.valueOf(offset));
        q.put("limit", String.valueOf(limit));
        return send("GET", PREFIX, "/users/" + enc(userId) + "/blocks", q, null).as(BlockPage.class);
    }

    private static String blockPath(String userId, String target) {
        return "/users/" + enc(userId) + "/blocks/" + enc(target);
    }

    // ---- 好友 ----

    /** 建立双向好友，不设备注。 */
    public FriendItem addFriend(String userId, String target) {
        return addFriend(userId, target, "");
    }

    /**
     * 建立双向好友，不看加好友方式与黑名单；双方须已导入、未注销且是普通用户。幂等。
     *
     * @param remark 非空时设 userId 一侧的备注
     * @return userId 一侧的好友项
     */
    public FriendItem addFriend(String userId, String target, String remark) {
        Object body = remark == null || remark.isEmpty() ? null : obj("remark", remark);
        return send("PUT", PREFIX, friendPath(userId, target), null, body).as(FriendItem.class);
    }

    /** 解除好友，只删 userId 一侧。幂等。 */
    public void removeFriend(String userId, String target) {
        removeFriend(userId, target, false);
    }

    /** 解除好友：both 为 false 只删 userId 一侧，为 true 双向都删。幂等。 */
    public void removeFriend(String userId, String target, boolean both) {
        Map<String, String> q = null;
        if (both) {
            q = new LinkedHashMap<>();
            q.put("both", "true");
        }
        send("DELETE", PREFIX, friendPath(userId, target), q, null);
    }

    /** 批量建立好友，1–100 对，每对双向建立，任一不合法整批拒绝。 */
    public CountResult importFriends(List<FriendPair> pairs) {
        ArrayList<Map<String, Object>> list = new ArrayList<>(pairs.size());
        for (FriendPair p : pairs) {
            Map<String, Object> m = new LinkedHashMap<>();
            m.put("user_id", p.userId);
            m.put("friend_id", p.friendId);
            list.add(m);
        }
        return send("POST", PREFIX, "/friends/batch", null, obj("pairs", list)).as(CountResult.class);
    }

    /** 好友列表第一页（200 条）。 */
    public FriendPage friends(String userId) {
        return friends(userId, "", 200);
    }

    /** 好友列表一页（200 条）。 */
    public FriendPage friends(String userId, String cursor) {
        return friends(userId, cursor, 200);
    }

    /** 好友列表，按 user_id 升序翻页；nextCursor 为空串即没有下一页。 */
    public FriendPage friends(String userId, String cursor, int limit) {
        Map<String, String> q = new LinkedHashMap<>();
        q.put("limit", String.valueOf(limit));
        putCursor(q, cursor);
        return send("GET", PREFIX, "/users/" + enc(userId) + "/friends", q, null).as(FriendPage.class);
    }

    private static String friendPath(String userId, String target) {
        return "/users/" + enc(userId) + "/friends/" + enc(target);
    }

    // ---- 会话 ----

    /** 按「用户 + 对方」查会话设置；对方为 {@code @cs} 或 {@code @cs:<主体标识>} 即客服会话。查不到抛 VALIDATION（HTTP 404）。 */
    public ConversationSettings conversationSettings(String userId, String peerId) {
        return send("GET", PREFIX, convPath(userId, peerId), null, null).as(ConversationSettings.class);
    }

    /**
     * 改会话设置，pinned 与 muted 至少给一个。
     *
     * @param pinned 置顶，null 不改
     * @param muted  免打扰，null 不改
     */
    public ConversationSettings setConversationSettings(String userId, String peerId, Boolean pinned, Boolean muted) {
        Map<String, Object> body = new LinkedHashMap<>();
        if (pinned != null) {
            body.put("pinned", pinned);
        }
        if (muted != null) {
            body.put("muted", muted);
        }
        return send("PUT", PREFIX, convPath(userId, peerId) + "/settings", null, body).as(ConversationSettings.class);
    }

    /** 清空该用户这一侧的聊天记录。 */
    public ConversationSettings clearConversation(String userId, String peerId) {
        return send("POST", PREFIX, convPath(userId, peerId) + "/clear", null, null).as(ConversationSettings.class);
    }

    /** 删除会话：清空 + 从列表移除 + 取消置顶，免打扰保留。 */
    public ConversationSettings deleteConversation(String userId, String peerId) {
        return send("DELETE", PREFIX, convPath(userId, peerId), null, null).as(ConversationSettings.class);
    }

    private static String convPath(String userId, String peerId) {
        return "/users/" + enc(userId) + "/conversations/" + enc(peerId);
    }

    // ---- 消息 ----

    /**
     * 以某用户身份发单聊消息。
     *
     * @param content 按 type 的消息内容，如 text 为 {@code Map.of("text", "你好")}
     */
    public Message sendMessage(String from, String to, String type, Map<String, ?> content, String clientMsgId) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("from", from);
        body.put("to", to);
        body.put("type", type);
        body.put("content", content == null ? new LinkedHashMap<>() : content);
        body.put("client_msg_id", clientMsgId);
        return send("POST", PREFIX, "/messages", null, body).as(Message.class);
    }

    /** 以某用户身份发群消息，不 @ 人。 */
    public Message sendGroupMessage(String from, String groupId, String type, Map<String, ?> content, String clientMsgId) {
        return sendGroupMessage(from, groupId, type, content, clientMsgId, null);
    }

    /**
     * 以某用户身份发群消息（from 须在群里，不查禁言，可以 @all）。需服务端 ≥ v1.25.0
     *
     * @param at 只对 text 有效：被 @ 的 user_id，{@code @all} 为 @所有人；null 或空列表不 @
     */
    public Message sendGroupMessage(String from, String groupId, String type, Map<String, ?> content, String clientMsgId,
                                    List<String> at) {
        Map<String, Object> c = content == null ? new LinkedHashMap<>() : new LinkedHashMap<>(content);
        if (at != null && !at.isEmpty()) {
            c.put("at", at);
        }
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("from", from);
        body.put("group_id", groupId);
        body.put("type", type);
        body.put("content", c);
        body.put("client_msg_id", clientMsgId);
        return send("POST", PREFIX, "/messages", null, body).as(Message.class);
    }

    /** 撤回消息：不限时、不看站点开关，用于处理违规内容。不存在抛 VALIDATION（HTTP 404）。 */
    public Message recallMessage(long messageId) {
        return send("POST", PREFIX, "/messages/" + messageId + "/recall", null, null).as(Message.class);
    }

    // ---- 历史 ----

    /** 会话最新一页消息（30 条）。 */
    public MessagePage history(long conversationId) {
        return history(conversationId, null, null, 30);
    }

    /**
     * 拉会话消息。
     *
     * @param afterSeq  只要 seq 大于它的（补拉），null 不限
     * @param beforeSeq 只要 seq 小于它的（翻历史），null 不限
     */
    public MessagePage history(long conversationId, Long afterSeq, Long beforeSeq, int limit) {
        Map<String, String> q = new LinkedHashMap<>();
        q.put("limit", String.valueOf(limit));
        if (afterSeq != null) {
            q.put("after_seq", String.valueOf(afterSeq));
        }
        if (beforeSeq != null) {
            q.put("before_seq", String.valueOf(beforeSeq));
        }
        return send("GET", PREFIX, "/conversations/" + conversationId + "/messages", q, null).as(MessagePage.class);
    }

    // ---- 群（需服务端 ≥ v1.25.0）----

    /** 建群，只有群主。 */
    public CreateGroupResult createGroup(String ownerId) {
        return createGroup(ownerId, null);
    }

    /**
     * 建群（系统身份，不查黑名单与好友，不受每人建群上限限制）。
     *
     * @param options 群号、群名、头像、首批成员，null 都不给
     * @return 群资料（role 为群主 2）与首批成员里被跳过的人（not_found / disabled 等）
     */
    public CreateGroupResult createGroup(String ownerId, CreateGroupOptions options) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("owner_id", ownerId);
        if (options != null) {
            putIfSet(body, "group_id", options.groupId);
            putIfSet(body, "name", options.name);
            putIfSet(body, "avatar_url", options.avatarUrl);
            putIfSet(body, "members", options.members);
        }
        return send("POST", PREFIX, "/groups", null, body).as(CreateGroupResult.class);
    }

    /** 群资料；已解散的照样返回（dismissed 为 true），群号不存在抛 IM_GROUP_NOT_FOUND。 */
    public Group group(String groupId) {
        return send("GET", PREFIX, groupPath(groupId), null, null).as(Group.class);
    }

    /** 改群资料，只改设了的字段，至少一项。 */
    public Group updateGroup(String groupId, UpdateGroupOptions fields) {
        Map<String, Object> body = new LinkedHashMap<>();
        putIfSet(body, "name", fields.name);
        putIfSet(body, "avatar_url", fields.avatarUrl);
        putIfSet(body, "notice", fields.notice);
        putIfSet(body, "mute_all", fields.muteAll);
        putIfSet(body, "invite_admin_only", fields.inviteAdminOnly);
        return send("PUT", PREFIX, groupPath(groupId), null, body).as(Group.class);
    }

    /** 解散群：全员退出，聊天记录保留。 */
    public void dismissGroup(String groupId) {
        send("DELETE", PREFIX, groupPath(groupId), null, null);
    }

    /** 在群成员第一页（50 人）。 */
    public GroupMemberPage groupMembers(String groupId) {
        return groupMembers(groupId, "", 50);
    }

    /** 在群成员一页（50 人）。 */
    public GroupMemberPage groupMembers(String groupId, String cursor) {
        return groupMembers(groupId, cursor, 50);
    }

    /** 在群成员，按进群先后翻页；nextCursor 为空串即没有下一页。 */
    public GroupMemberPage groupMembers(String groupId, String cursor, int limit) {
        Map<String, String> q = new LinkedHashMap<>();
        q.put("limit", String.valueOf(limit));
        putCursor(q, cursor);
        return send("GET", PREFIX, groupPath(groupId) + "/members", q, null).as(GroupMemberPage.class);
    }

    /** 拉人进群，1–50 人；加完超人数上限整批抛 IM_GROUP_FULL。 */
    public AddGroupMembersResult addGroupMembers(String groupId, List<String> userIds) {
        return send("POST", PREFIX, groupPath(groupId) + "/members", null, obj("user_ids", userIds))
                .as(AddGroupMembersResult.class);
    }

    /** 移出群成员；群主不能移出（先转让）。 */
    public void removeGroupMember(String groupId, String userId) {
        send("DELETE", PREFIX, groupMemberPath(groupId, userId), null, null);
    }

    /**
     * 设群成员角色或禁言，至少给一个。
     *
     * @param role        0 成员 / 1 管理员，null 不改（转让群主走 transferGroup）
     * @param muteMinutes 禁言分钟数 0–43200，0 解除，null 不改
     */
    public GroupMemberRole setGroupMember(String groupId, String userId, Integer role, Integer muteMinutes) {
        Map<String, Object> body = new LinkedHashMap<>();
        putIfSet(body, "role", role);
        putIfSet(body, "mute_minutes", muteMinutes);
        return send("PUT", PREFIX, groupMemberPath(groupId, userId), null, body).as(GroupMemberRole.class);
    }

    /** 转让群主，原群主变成员。 */
    public void transferGroup(String groupId, String userId) {
        send("POST", PREFIX, groupPath(groupId) + "/transfer", null, obj("user_id", userId));
    }

    /** 该用户在的群第一页（50 个）。 */
    public GroupPage userGroups(String userId) {
        return userGroups(userId, "", 50);
    }

    /** 该用户在的群一页（50 个）。 */
    public GroupPage userGroups(String userId, String cursor) {
        return userGroups(userId, cursor, 50);
    }

    /** 该用户在的群（已退、已解散的不列），每项带他的 role；nextCursor 为空串即没有下一页。 */
    public GroupPage userGroups(String userId, String cursor, int limit) {
        Map<String, String> q = new LinkedHashMap<>();
        q.put("limit", String.valueOf(limit));
        putCursor(q, cursor);
        return send("GET", PREFIX, "/users/" + enc(userId) + "/groups", q, null).as(GroupPage.class);
    }

    private static String groupPath(String groupId) {
        return "/groups/" + enc(groupId);
    }

    private static String groupMemberPath(String groupId, String userId) {
        return groupPath(groupId) + "/members/" + enc(userId);
    }

    // ---- 客服 ----

    /** 建或改客服主体，头像为空串，不改已有设置。 */
    public ServiceRef upsertService(String serviceId, String name) {
        return upsertService(serviceId, name, "", null);
    }

    /** 建或改客服主体，不改已有设置。 */
    public ServiceRef upsertService(String serviceId, String name, String avatarUrl) {
        return upsertService(serviceId, name, avatarUrl, null);
    }

    /**
     * 建或改一个客服主体，返回 serviceId 与 userId（用户给它发消息用的 {@code @cs:<主体标识>}）。
     *
     * @param settings null 不改已有设置；给了就整个替换，其中没设的项用站点设置
     */
    public ServiceRef upsertService(String serviceId, String name, String avatarUrl, ServiceSettings settings) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("name", name);
        body.put("avatar_url", avatarUrl);
        putIfSet(body, "settings", settings);
        return send("PUT", CS_PREFIX, servicePath(serviceId), null, body).as(ServiceRef.class);
    }

    /**
     * 启停主体：1 启用，0 停用（用户发不进来，未结束的接待结束，坐席断开）。
     * 平台停用的（blocked=1）你方启用了也不接待。
     */
    public ServiceStatus setServiceStatus(String serviceId, int status) {
        return send("PATCH", CS_PREFIX, servicePath(serviceId), null, obj("status", status)).as(ServiceStatus.class);
    }

    /** 主体资料、坐席数、在线坐席数与排队数。 */
    public ServiceSummary serviceSummary(String serviceId) {
        return send("GET", CS_PREFIX, servicePath(serviceId) + "/summary", null, null).as(ServiceSummary.class);
    }

    /** 主体列表第一页（50 个）。 */
    public ServicePage services() {
        return services("", 50);
    }

    /** 主体列表一页（50 个）。 */
    public ServicePage services(String cursor) {
        return services(cursor, 50);
    }

    /** 主体列表，对账用；nextCursor 为空串即没有下一页。需服务端 ≥ v1.21.0，下同。 */
    public ServicePage services(String cursor, int limit) {
        Map<String, String> q = new LinkedHashMap<>();
        putCursor(q, cursor);
        q.put("limit", String.valueOf(limit));
        return send("GET", CS_PREFIX, "/services", q, null).as(ServicePage.class);
    }

    /** 主体在职的全部坐席。 */
    public List<ServiceAgent> serviceAgents(String serviceId) {
        return send("GET", CS_PREFIX, servicePath(serviceId) + "/agents", null, null).items(ServiceAgent.class);
    }

    /**
     * 坐席整份替换：多的移除，少的补上，没变的不动；空列表是全部移除。
     * 最多 500 个，externalId 不区分大小写、不能重复。
     */
    public ReplaceAgentsResult replaceServiceAgents(String serviceId, List<ServiceAgentInput> agents) {
        return send("PUT", CS_PREFIX, servicePath(serviceId) + "/agents", null, obj("agents", agentList(agents)))
                .as(ReplaceAgentsResult.class);
    }

    /** 主体未结束的接待（排队中与接待中），最多 200 条。 */
    public List<ServiceSession> serviceSessions(String serviceId) {
        return send("GET", CS_PREFIX, servicePath(serviceId) + "/sessions", null, null).items(ServiceSession.class);
    }

    /** 批量导入主体与坐席，首次接入用：最多 100 个主体、合计 500 个坐席。遇错即停，可整批重试。 */
    public ImportServicesResult importServices(List<ServiceInput> services) {
        List<Map<String, Object>> list = new ArrayList<>(services.size());
        for (ServiceInput s : services) {
            Map<String, Object> m = new LinkedHashMap<>();
            m.put("service_id", s.serviceId);
            m.put("name", s.name);
            putIfSet(m, "avatar_url", s.avatarUrl);
            putIfSet(m, "settings", s.settings);
            if (s.agents != null) {
                m.put("agents", agentList(s.agents));
            }
            list.add(m);
        }
        return send("POST", CS_PREFIX, "/services/batch", null, obj("services", list)).as(ImportServicesResult.class);
    }

    /** 建或改一名坐席，接待上限用默认。 */
    public AgentRef upsertServiceAgent(String serviceId, String externalId, String nickname) {
        return upsertServiceAgent(serviceId, externalId, nickname, null);
    }

    /**
     * 建或改一名坐席（你方员工）；移除过的重新启用。
     *
     * @param maxConcurrent 同时接待上限，null 不发
     */
    public AgentRef upsertServiceAgent(String serviceId, String externalId, String nickname, Integer maxConcurrent) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("nickname", nickname);
        putIfSet(body, "max_concurrent", maxConcurrent);
        return send("PUT", CS_PREFIX, agentPath(serviceId, externalId), null, body).as(AgentRef.class);
    }

    /** 移除坐席：令牌失效、断开，接待中的转回排队。本来就不在的也算成功。返回的 agentId 为 0。 */
    public AgentRef removeServiceAgent(String serviceId, String externalId) {
        return send("DELETE", CS_PREFIX, agentPath(serviceId, externalId), null, null).as(AgentRef.class);
    }

    /** 签坐席令牌（2 小时，工作台页面自动续期）。签之前请自己确认该员工有权限。 */
    public Token issueAgentToken(String serviceId, String externalId) {
        return send("POST", CS_PREFIX, agentPath(serviceId, externalId) + "/token", null, null).as(Token.class);
    }

    private static List<Map<String, Object>> agentList(List<ServiceAgentInput> agents) {
        List<Map<String, Object>> list = new ArrayList<>(agents.size());
        for (ServiceAgentInput a : agents) {
            Map<String, Object> m = new LinkedHashMap<>();
            m.put("external_id", a.externalId);
            m.put("nickname", a.nickname);
            putIfSet(m, "max_concurrent", a.maxConcurrent);
            list.add(m);
        }
        return list;
    }

    private static String servicePath(String serviceId) {
        return "/services/" + enc(serviceId);
    }

    private static String agentPath(String serviceId, String externalId) {
        return servicePath(serviceId) + "/agents/" + enc(externalId);
    }

    // ---- 核心 ----

    private static Map<String, Object> obj(String key, Object value) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put(key, value);
        return m;
    }

    private static void putIfSet(Map<String, Object> m, String key, Object value) {
        if (value != null) {
            m.put(key, value);
        }
    }

    /** 列表游标：null 与空串都不发。 */
    static void putCursor(Map<String, String> q, String cursor) {
        if (cursor != null && !cursor.isEmpty()) {
            q.put("cursor", cursor);
        }
    }

    /**
     * 发请求并解开响应包。body 为 null 时不带请求体；query 按插入顺序拼。
     * 业务错误、非 JSON 响应、网络错误都抛 {@link ImException}。
     */
    Response send(String method, String prefix, String path, Map<String, String> query, Object body) {
        StringBuilder url = new StringBuilder(baseUrl).append(prefix).append(path);
        if (query != null && !query.isEmpty()) {
            char sep = '?';
            for (Map.Entry<String, String> e : query.entrySet()) {
                url.append(sep).append(enc(e.getKey())).append('=').append(enc(e.getValue()));
                sep = '&';
            }
        }
        HttpRequest.BodyPublisher publisher;
        if (body == null) {
            publisher = HttpRequest.BodyPublishers.noBody();
        } else {
            try {
                publisher = HttpRequest.BodyPublishers.ofString(MAPPER.writeValueAsString(body), StandardCharsets.UTF_8);
            } catch (JsonProcessingException e) {
                throw new IllegalArgumentException("请求体无法编码为 JSON：" + e.getOriginalMessage(), e);
            }
        }
        HttpRequest req = HttpRequest.newBuilder(URI.create(url.toString()))
                .timeout(timeout)
                .header("X-Api-Key", apiKey)
                .header("Content-Type", "application/json")
                .method(method, publisher)
                .build();

        HttpResponse<String> res;
        try {
            res = http.send(req, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        } catch (IOException e) {
            throw new ImException("NETWORK", e.getMessage() != null ? e.getMessage() : e.toString(), 0, e);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new ImException("NETWORK", "请求被中断", 0, e);
        }

        int status = res.statusCode();
        JsonNode root;
        try {
            root = MAPPER.readTree(res.body());
        } catch (IOException e) {
            root = null;
        }
        if (root == null || !root.isObject() || !root.has("code")) {
            throw new ImException("INTERNAL", "响应不是合法的 JSON 响应包（HTTP " + status + "）", status, null);
        }
        JsonNode code = root.get("code");
        if (!(code.isIntegralNumber() && code.canConvertToLong() && code.asLong() == 0)) {
            throw new ImException(scalar(code), scalar(root.get("message")), status, null);
        }
        JsonNode data = root.get("data");
        return new Response(status, data != null && data.isObject() ? (ObjectNode) data : MAPPER.createObjectNode());
    }

    /** 照 PHP 的 (string) 转换：字符串原样、null 与缺失为空串、其余取 JSON 文本。 */
    private static String scalar(JsonNode n) {
        if (n == null || n.isNull()) {
            return "";
        }
        return n.isTextual() ? n.textValue() : n.toString();
    }

    /** 解开后的响应：HTTP 状态与 data（缺失、null、不是对象时为空对象）。 */
    static final class Response {
        final int status;
        final ObjectNode data;

        Response(int status, ObjectNode data) {
            this.status = status;
            this.data = data;
        }

        <T> T as(Class<T> type) {
            try {
                return MAPPER.treeToValue(data, type);
            } catch (JsonProcessingException | IllegalArgumentException e) {
                throw new ImException("INTERNAL", "响应字段不符合约定：" + e.getMessage(), status, e);
            }
        }

        /** 取 data.items 转成列表；没有或不是数组时为空列表。 */
        <T> List<T> items(Class<T> type) {
            JsonNode items = data.get("items");
            if (items == null || !items.isArray()) {
                return new ArrayList<>();
            }
            try {
                return MAPPER.convertValue(items, MAPPER.getTypeFactory().constructCollectionType(List.class, type));
            } catch (IllegalArgumentException e) {
                throw new ImException("INTERNAL", "响应字段不符合约定：" + e.getMessage(), status, e);
            }
        }
    }

    private static final char[] HEX = "0123456789ABCDEF".toCharArray();

    /** 与 PHP rawurlencode 逐字节一致：按 UTF-8 字节，除 A-Za-z0-9-_.~ 外一律 %XX（大写）。 */
    static String enc(String s) {
        byte[] bytes = s.getBytes(StandardCharsets.UTF_8);
        StringBuilder sb = new StringBuilder(bytes.length * 3);
        for (byte b : bytes) {
            int c = b & 0xFF;
            if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')
                    || c == '-' || c == '_' || c == '.' || c == '~') {
                sb.append((char) c);
            } else {
                sb.append('%').append(HEX[c >> 4]).append(HEX[c & 0xF]);
            }
        }
        return sb.toString();
    }
}
