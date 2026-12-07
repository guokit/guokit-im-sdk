package com.guokit.im.server;

import org.junit.jupiter.api.Test;

import java.nio.charset.StandardCharsets;

import static org.junit.jupiter.api.Assertions.*;

class ImCallbackTest {
    // 三门语言共用的固定向量（spec 第 4 节）
    private static final String SECRET = "s3cret";
    private static final String TS = "1700000000";
    private static final long NOW = 1700000000L;
    private static final byte[] BODY = "{\"event\":\"before_send\",\"data\":{\"from\":\"u1\",\"to\":\"u2\"}}".getBytes(StandardCharsets.UTF_8);
    private static final String SIG = "5875f644ee21d2b48c6b85c0e89d675b8cb522edc45884eaa7f8442b392b6917";

    private static String invalid(byte[] body, String ts, String sig, long now) {
        return assertThrows(ImException.class, () -> ImCallback.verify(body, ts, sig, SECRET, 300, now)).getErrorCode();
    }

    @Test
    void verifyOk() {
        CallbackEvent e = ImCallback.verify(BODY, TS, SIG, SECRET, 300, NOW + 300);
        assertEquals("before_send", e.getName());
        assertEquals("u1", e.getData().get("from"));
    }

    @Test
    void verifyRejects() {
        byte[] tampered = BODY.clone();
        tampered[tampered.length - 3] = '3'; // "u2" → "u3"
        assertEquals("CALLBACK_INVALID", invalid(tampered, TS, SIG, NOW));
        assertEquals("CALLBACK_INVALID", invalid(BODY, TS, SIG.toUpperCase(), NOW)); // 区分大小写
        assertEquals("CALLBACK_INVALID", invalid(BODY, TS, SIG, NOW + 301)); // 过期
        assertEquals("CALLBACK_INVALID", invalid(BODY, "17e8", SIG, NOW));
        assertEquals("CALLBACK_INVALID", invalid(BODY, "", SIG, NOW));
        assertEquals("CALLBACK_INVALID", invalid(BODY, null, SIG, NOW));
    }

    @Test
    void replies() {
        assertEquals("{\"code\":0,\"data\":{\"allow\":true}}", ImCallback.allow());
        assertEquals("{\"code\":0,\"data\":{\"allow\":false,\"reason\":\"含中文/斜杠\"}}", ImCallback.reject("含中文/斜杠"));
        assertEquals("{\"code\":0}", ImCallback.ack());
    }
}
