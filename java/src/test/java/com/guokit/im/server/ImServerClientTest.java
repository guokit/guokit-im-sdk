package com.guokit.im.server;

import com.sun.net.httpserver.HttpServer;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.http.HttpTimeoutException;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;

class ImServerClientTest {
    private HttpServer server;
    private String base;
    private ImServerClient im;

    // 假服务下一次要回的响应，与它收到的请求
    private int status;
    private String reply;
    private long delayMs;
    private final List<String[]> seen = new ArrayList<>(); // method, rawPath, rawQuery, body, X-Api-Key, Content-Type

    @BeforeEach
    void start() throws IOException {
        server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/", ex -> {
            byte[] in = ex.getRequestBody().readAllBytes();
            seen.add(new String[]{ex.getRequestMethod(), ex.getRequestURI().getRawPath(), ex.getRequestURI().getRawQuery(),
                    new String(in, StandardCharsets.UTF_8), ex.getRequestHeaders().getFirst("X-Api-Key"),
                    ex.getRequestHeaders().getFirst("Content-Type")});
            if (delayMs > 0) {
                try {
                    Thread.sleep(delayMs);
                } catch (InterruptedException ignored) {
                }
            }
            byte[] out = reply.getBytes(StandardCharsets.UTF_8);
            ex.sendResponseHeaders(status, out.length);
            try (OutputStream os = ex.getResponseBody()) {
                os.write(out);
            }
        });
        server.start();
        base = "http://127.0.0.1:" + server.getAddress().getPort();
        im = new ImServerClient(base, "imk_test");
    }

    @AfterEach
    void stop() {
        server.stop(0);
    }

    private void ok(String dataJson) {
        status = 200;
        reply = "{\"code\":0,\"message\":\"ok\",\"data\":" + dataJson + "}";
    }

    private String[] last() {
        return seen.get(seen.size() - 1);
    }

    @Test
    void pingKeepsSubPathAndSendsHeaders() {
        ok("{\"app_id\":3,\"name\":\"演示\",\"extra\":1}");
        PingResult p = new ImServerClient(base + "/im/", "imk_test").ping();
        assertEquals(3, p.getAppId());
        assertEquals("演示", p.getName());
        String[] r = last();
        assertEquals("GET", r[0]);
        assertEquals("/im/api/im/v1/server/ping", r[1]);
        assertEquals("imk_test", r[4]);
        assertEquals("application/json", r[5]);
    }

    @Test
    void users() {
        ok("{\"user_id\":\"a@b\"}");
        assertEquals("a@b", im.upsertUser("a@b", "张三").getUserId());
        assertEquals("PUT", last()[0]);
        assertEquals("/api/im/v1/server/users/a%40b", last()[1]);
        assertEquals("{\"nickname\":\"张三\",\"avatar_url\":\"\"}", last()[3]);

        im.upsertUser("u1", "张三", "", "zhangsan");
        assertEquals("{\"nickname\":\"张三\",\"avatar_url\":\"\",\"search_key\":\"zhangsan\"}", last()[3]);

        ok("{\"count\":2}");
        assertEquals(2, im.importUsers(Arrays.asList(new UserInput("u1", "甲", ""), new UserInput("u2", "乙", "", ""))).getCount());
        assertEquals("{\"users\":[{\"user_id\":\"u1\",\"nickname\":\"甲\",\"avatar_url\":\"\"},"
                + "{\"user_id\":\"u2\",\"nickname\":\"乙\",\"avatar_url\":\"\",\"search_key\":\"\"}]}", last()[3]);

        ok("{\"items\":[{\"user_id\":\"u2\",\"online\":true},{\"user_id\":\"u1\",\"online\":false}]}");
        Map<String, Boolean> online = im.onlineStatus(Arrays.asList("u2", "u1"));
        assertEquals(Arrays.asList("u2", "u1"), new ArrayList<>(online.keySet()));
        assertEquals(true, online.get("u2"));
        assertEquals("{\"user_ids\":[\"u2\",\"u1\"]}", last()[3]);

        ok("{\"token\":\"t1\",\"expires_at\":\"2026-12-08 10:00:00\"}");
        Token t = im.issueToken("u 2");
        assertEquals("t1", t.getToken());
        assertEquals("2026-12-08 10:00:00", t.getExpiresAt());
        assertEquals("POST", last()[0]);
        assertEquals("/api/im/v1/server/users/u%202/token", last()[1]);

        ok("{}");
        im.deleteUser("u 1");
        assertEquals("DELETE", last()[0]);
        assertEquals("/api/im/v1/server/users/u%201", last()[1]);
    }

    @Test
    void exportUserAndMessages() {
        ok("{\"user\":{\"user_id\":\"u1\",\"status\":1},\"conversations\":[{\"conversation_id\":7,\"type\":\"group\","
                + "\"peer_user_id\":\"\",\"last_msg_at\":null,\"group_id\":\"g1\",\"group_name\":\"群\",\"role\":2,\"quit\":false}],"
                + "\"blocks\":[{\"user_id\":\"u3\",\"created_at\":\"2026-12-01 00:00:00\"}],\"friends\":[{\"user_id\":\"u2\",\"group_ids\":[5]}],"
                + "\"friend_groups\":[],\"friend_requests\":[{\"user_id\":\"u4\",\"referrer_user_id\":\"u5\"}],"
                + "\"devices\":[{\"platform\":\"ios\",\"device_id\":\"d1\",\"app_version\":\"1.0\"}]}");
        UserExport x = im.exportUser("u1");
        assertEquals("/api/im/v1/server/users/u1/export", last()[1]);
        assertEquals("u1", x.getUser().getUserId());
        UserExport.Conversation c = x.getConversations().get(0);
        assertEquals(7, c.getConversationId());
        assertNull(c.getLastMsgAt());
        assertEquals("g1", c.getGroupId());
        assertEquals(2, c.getRole());
        assertEquals("u3", x.getBlocks().get(0).getUserId());
        assertEquals(Collections.singletonList(5L), x.getFriends().get(0).getGroupIds());
        assertEquals("u5", x.getFriendRequests().get(0).getReferrerUserId());
        assertEquals("d1", x.getDevices().get(0).getDeviceId());

        ok("{\"items\":[{\"id\":9,\"type\":\"text\",\"content\":{\"text\":\"hi\"},\"recalled_at\":\"2026-12-01 00:00:00\",\"recalled_by\":\"server\"}],"
                + "\"next_cursor\":\"9\"}");
        ExportMessagePage page = im.exportMessages("u1");
        assertEquals("limit=100", last()[2]);
        assertEquals("9", page.getNextCursor());
        assertEquals("hi", page.getItems().get(0).getContent().get("text"));
        assertEquals("server", page.getItems().get(0).getRecalledBy());

        im.exportMessages("u1", "", 10);
        assertEquals("limit=10", last()[2]); // 空 cursor 不发
        im.exportMessages("u1", "42", 10);
        assertEquals("limit=10&cursor=42", last()[2]);
    }

    @Test
    void blocksAndFriends() {
        ok("{}");
        im.block("u1", "u@2");
        assertEquals("PUT", last()[0]);
        assertEquals("/api/im/v1/server/users/u1/blocks/u%402", last()[1]);

        ok("{\"items\":[{\"user_id\":\"u2\",\"nickname\":\"\",\"avatar_url\":\"\",\"created_at\":\"2026-12-01 00:00:00\"}],\"has_more\":true}");
        BlockPage bp = im.blocks("u1");
        assertEquals("offset=0&limit=50", last()[2]);
        assertTrue(bp.isHasMore());
        assertEquals("u2", bp.getItems().get(0).getUserId());

        ok("{\"user_id\":\"u2\",\"remark\":\"老李\",\"group_ids\":[],\"mutual\":true}");
        FriendItem f = im.addFriend("u1", "u2", "老李");
        assertEquals("老李", f.getRemark());
        assertTrue(f.isMutual());
        assertEquals("{\"remark\":\"老李\"}", last()[3]);
        im.addFriend("u1", "u2");
        assertEquals("", last()[3]); // 不设备注不带请求体

        ok("{}");
        im.removeFriend("u1", "u2", true);
        assertEquals("DELETE", last()[0]);
        assertEquals("both=true", last()[2]);
        im.removeFriend("u1", "u2");
        assertNull(last()[2]);

        ok("{\"items\":[],\"next_cursor\":\"\"}");
        assertEquals("", im.friends("u1", "u0").getNextCursor());
        assertEquals("limit=200&cursor=u0", last()[2]);
    }

    @Test
    void conversationAndMessages() {
        ok("{\"conversation_id\":7,\"peer_user_id\":\"@cs\",\"pinned\":true,\"pinned_at\":null,\"muted\":false,"
                + "\"clear_seq\":0,\"unread\":3,\"visible\":true}");
        ConversationSettings s = im.setConversationSettings("u1", "@cs", true, null);
        assertEquals("PUT", last()[0]);
        assertEquals("/api/im/v1/server/users/u1/conversations/%40cs/settings", last()[1]);
        assertEquals("{\"pinned\":true}", last()[3]);
        assertEquals(7, s.getConversationId());
        assertTrue(s.isPinned());
        assertNull(s.getPinnedAt());
        assertEquals(3, s.getUnread());

        ok("{\"id\":9,\"conversation_id\":7,\"seq\":4,\"cseq\":4,\"from\":\"u1\",\"group_id\":\"g1\",\"type\":\"text\","
                + "\"content\":{\"text\":\"hi\",\"at\":[\"@all\"]},\"client_msg_id\":\"c1\",\"created_at\":\"2026-12-01 00:00:00\"}");
        Message m = im.sendGroupMessage("u1", "g1", "text", Collections.singletonMap("text", "hi"), "c1",
                Collections.singletonList("@all"));
        assertEquals("{\"from\":\"u1\",\"group_id\":\"g1\",\"type\":\"text\",\"content\":{\"text\":\"hi\",\"at\":[\"@all\"]},"
                + "\"client_msg_id\":\"c1\"}", last()[3]);
        assertEquals(9, m.getId());
        assertEquals("g1", m.getGroupId());
        assertNull(m.getSenderRole());

        im.recallMessage(9);
        assertEquals("/api/im/v1/server/messages/9/recall", last()[1]);

        ok("{\"items\":[{\"id\":9,\"seq\":4}],\"has_more\":false}");
        MessagePage mp = im.history(7, 3L, null, 30);
        assertEquals("/api/im/v1/server/conversations/7/messages", last()[1]);
        assertEquals("limit=30&after_seq=3", last()[2]);
        assertEquals(4, mp.getItems().get(0).getSeq());
        assertFalse(mp.isHasMore());
    }

    @Test
    void groups() {
        ok("{\"group\":{\"group_id\":\"g1\",\"conversation_id\":12,\"owner_id\":\"u1\",\"notice_at\":null,\"member_count\":2,"
                + "\"role\":2,\"quit\":false},\"skipped\":[{\"user_id\":\"gone\",\"reason\":\"not_found\"}]}");
        CreateGroupResult cg = im.createGroup("u1", new CreateGroupOptions().setGroupId("g1").setMembers(Arrays.asList("u2", "gone")));
        assertEquals("POST", last()[0]);
        assertEquals("/api/im/v1/server/groups", last()[1]);
        assertEquals("{\"owner_id\":\"u1\",\"group_id\":\"g1\",\"members\":[\"u2\",\"gone\"]}", last()[3]);
        assertEquals(12, cg.getGroup().getConversationId());
        assertEquals(2, cg.getGroup().getRole());
        assertNull(cg.getGroup().getNoticeAt());
        assertEquals("not_found", cg.getSkipped().get(0).getReason());

        ok("{\"user_id\":\"u 2\",\"role\":1,\"mute_until\":null}");
        GroupMemberRole r = im.setGroupMember("g1", "u 2", null, 0);
        assertEquals("PUT", last()[0]);
        assertEquals("/api/im/v1/server/groups/g1/members/u%202", last()[1]);
        assertEquals("{\"mute_minutes\":0}", last()[3]);
        assertEquals(1, r.getRole());
        assertNull(r.getMuteUntil());

        ok("{\"items\":[{\"group_id\":\"g1\",\"role\":1}],\"next_cursor\":\"12\"}");
        GroupPage gp = im.userGroups("u1");
        assertEquals("/api/im/v1/server/users/u1/groups", last()[1]);
        assertEquals("limit=50", last()[2]);
        assertEquals("12", gp.getNextCursor());
        assertEquals(1, gp.getItems().get(0).getRole());
        im.userGroups("u1", "12", 20);
        assertEquals("limit=20&cursor=12", last()[2]);
    }

    @Test
    void services() {
        ok("{\"service_id\":\"shop1\",\"user_id\":\"@cs:shop1\"}");
        ServiceRef ref = im.upsertService("a@b", "客服", "", new ServiceSettings().setWelcomeText("你好").setRatingEnabled(true));
        assertEquals("PUT", last()[0]);
        assertEquals("/api/imcs/v1/server/services/a%40b", last()[1]);
        assertEquals("{\"name\":\"客服\",\"avatar_url\":\"\",\"settings\":{\"welcome_text\":\"你好\",\"rating_enabled\":true}}", last()[3]);
        assertEquals("@cs:shop1", ref.getUserId());
        im.upsertService("shop1", "客服", "", new ServiceSettings());
        assertEquals("{\"name\":\"客服\",\"avatar_url\":\"\",\"settings\":{}}", last()[3]);
        im.upsertService("shop1", "客服");
        assertEquals("{\"name\":\"客服\",\"avatar_url\":\"\"}", last()[3]); // 不传 settings 是不改

        ok("{\"items\":[{\"external_id\":\"e1\",\"nickname\":\"小王\",\"agent_id\":900001,\"max_concurrent\":5,"
                + "\"status\":\"online\",\"connected\":true}]}");
        List<ServiceAgent> agents = im.serviceAgents("shop1");
        assertEquals("GET", last()[0]);
        assertEquals("/api/imcs/v1/server/services/shop1/agents", last()[1]);
        assertEquals(1, agents.size());
        assertEquals(900001, agents.get(0).getAgentId());
        assertEquals("online", agents.get(0).getStatus());

        ok("{\"items\":[]}");
        im.services();
        assertEquals("limit=50", last()[2]); // 空 cursor 不发

        ok("{\"token\":\"at1\",\"expires_at\":\"2026-12-08 12:00:00\"}");
        Token t = im.issueAgentToken("shop1", "e@1");
        assertEquals("POST", last()[0]);
        assertEquals("/api/imcs/v1/server/services/shop1/agents/e%401/token", last()[1]);
        assertEquals("at1", t.getToken());
    }

    @Test
    void errors() throws IOException {
        status = 200;
        reply = "{\"code\":\"IM_USER_NOT_FOUND\",\"message\":\"用户不存在\",\"data\":{}}";
        ImException e = assertThrows(ImException.class, () -> im.kick("gone"));
        assertEquals("IM_USER_NOT_FOUND", e.getErrorCode());
        assertEquals("用户不存在", e.getMessage());
        assertEquals(200, e.getHttpStatus());

        status = 401;
        reply = "{\"code\":\"IM_KEY_INVALID\",\"message\":\"API Key 无效\"}";
        assertEquals(401, assertThrows(ImException.class, () -> im.ping()).getHttpStatus());

        status = 502;
        reply = "<html>Bad Gateway</html>";
        e = assertThrows(ImException.class, () -> im.ping());
        assertEquals("INTERNAL", e.getErrorCode());
        assertEquals(502, e.getHttpStatus());

        ok("null"); // data 为 null 当空对象
        assertNull(im.issueToken("u1").getToken());

        int closed;
        try (ServerSocket s = new ServerSocket(0)) {
            closed = s.getLocalPort();
        }
        e = assertThrows(ImException.class, () -> new ImServerClient("http://127.0.0.1:" + closed, "k").ping());
        assertEquals("NETWORK", e.getErrorCode());
        assertEquals(0, e.getHttpStatus());
        assertNotNull(e.getCause());

        ok("{}");
        delayMs = 1000;
        e = assertThrows(ImException.class, () -> im.timeout(Duration.ofMillis(200)).ping());
        assertEquals("NETWORK", e.getErrorCode());
        assertInstanceOf(HttpTimeoutException.class, e.getCause());
    }

    @Test
    void encodeMatchesRawurlencode() {
        assertEquals("a%20b%40c%3A%2F~-_.%2B%E4%B8%AD", ImServerClient.enc("a b@c:/~-_.+中"));
    }
}
