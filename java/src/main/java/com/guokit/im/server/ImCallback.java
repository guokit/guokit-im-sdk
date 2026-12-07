package com.guokit.im.server;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.JsonNode;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * 回调验签与应答体构造。必须用<b>原始请求体</b>验签，不要先解析成对象再编码。
 *
 * <pre>{@code
 * CallbackEvent e = ImCallback.verify(rawBody, request.getHeader("X-Im-Timestamp"),
 *         request.getHeader("X-Im-Signature"), secret);
 * }</pre>
 */
public final class ImCallback {
    /** 默认允许与本机时间相差的秒数。 */
    public static final long DEFAULT_WINDOW_SECONDS = 300;

    private static final TypeReference<Map<String, Object>> MAP = new TypeReference<Map<String, Object>>() {
    };

    private ImCallback() {
    }

    /** 验签（请求体按 UTF-8 取字节），时间窗口 300 秒。 */
    public static CallbackEvent verify(String rawBody, String timestamp, String signature, String secret) {
        return verify(rawBody.getBytes(StandardCharsets.UTF_8), timestamp, signature, secret);
    }

    /** 验签，时间窗口 300 秒。 */
    public static CallbackEvent verify(byte[] rawBody, String timestamp, String signature, String secret) {
        return verify(rawBody, timestamp, signature, secret, DEFAULT_WINDOW_SECONDS, System.currentTimeMillis() / 1000);
    }

    /**
     * 验签：时间戳须为纯数字且与 nowEpochSeconds 相差不超过 windowSeconds；
     * 签名为小写 hex(HMAC-SHA256(secret, timestamp + "\n" + rawBody))，区分大小写。任一不过抛 CALLBACK_INVALID。
     *
     * @param nowEpochSeconds 当前时间（Unix 秒），测试时可注入固定值
     */
    public static CallbackEvent verify(byte[] rawBody, String timestamp, String signature, String secret,
                                       long windowSeconds, long nowEpochSeconds) {
        if (timestamp == null || timestamp.isEmpty() || !allDigits(timestamp)) {
            throw invalid("回调时间戳缺失或不是数字");
        }
        long ts;
        try {
            ts = Long.parseLong(timestamp);
        } catch (NumberFormatException e) { // 超出 long 的纯数字，必然过期
            throw invalid("回调时间戳已过期");
        }
        if (Math.abs(nowEpochSeconds - ts) > windowSeconds) {
            throw invalid("回调时间戳已过期");
        }
        byte[] expect = hmacHex(secret, timestamp, rawBody).getBytes(StandardCharsets.US_ASCII);
        byte[] got = (signature == null ? "" : signature).getBytes(StandardCharsets.UTF_8);
        if (!MessageDigest.isEqual(expect, got)) {
            throw invalid("回调签名不匹配");
        }
        JsonNode payload;
        try {
            payload = ImServerClient.MAPPER.readTree(rawBody);
        } catch (IOException e) {
            payload = null;
        }
        if (payload == null || !payload.isObject() || !payload.path("event").isTextual()) {
            throw invalid("回调请求体不是合法的事件 JSON");
        }
        JsonNode data = payload.get("data");
        Map<String, Object> map = data != null && data.isObject()
                ? ImServerClient.MAPPER.convertValue(data, MAP)
                : new LinkedHashMap<>();
        return new CallbackEvent(payload.get("event").textValue(), map);
    }

    /** 放行：{"code":0,"data":{"allow":true}} */
    public static String allow() {
        Map<String, Object> data = new LinkedHashMap<>();
        data.put("allow", true);
        return json(envelope(data));
    }

    /** 拦截：{"code":0,"data":{"allow":false,"reason":"…"}}，中文与 / 不转义。 */
    public static String reject(String reason) {
        Map<String, Object> data = new LinkedHashMap<>();
        data.put("allow", false);
        data.put("reason", reason);
        return json(envelope(data));
    }

    /** 已收到：{"code":0} */
    public static String ack() {
        return json(envelope(null));
    }

    private static Map<String, Object> envelope(Map<String, Object> data) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("code", 0);
        if (data != null) {
            m.put("data", data);
        }
        return m;
    }

    private static String json(Map<String, Object> v) {
        try {
            // PHP json_encode 默认把 U+2028 / U+2029 转义成 \u2028 / \u2029，Jackson 不转，补上以保证逐字节一致
            return ImServerClient.MAPPER.writeValueAsString(v).replace("\u2028", "\\u2028").replace("\u2029", "\\u2029");
        } catch (JsonProcessingException e) {
            throw new IllegalStateException(e);
        }
    }

    private static boolean allDigits(String s) {
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c < '0' || c > '9') {
                return false;
            }
        }
        return true;
    }

    private static final char[] HEX = "0123456789abcdef".toCharArray();

    private static String hmacHex(String secret, String timestamp, byte[] rawBody) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(secret.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
            mac.update((timestamp + "\n").getBytes(StandardCharsets.UTF_8));
            byte[] sum = mac.doFinal(rawBody);
            char[] out = new char[sum.length * 2];
            for (int i = 0; i < sum.length; i++) {
                out[i * 2] = HEX[(sum[i] >> 4) & 0xF];
                out[i * 2 + 1] = HEX[sum[i] & 0xF];
            }
            return new String(out);
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException("HmacSHA256 不可用", e);
        }
    }

    private static ImException invalid(String message) {
        return new ImException("CALLBACK_INVALID", message);
    }
}
