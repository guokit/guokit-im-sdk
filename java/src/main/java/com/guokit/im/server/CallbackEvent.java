package com.guokit.im.server;

import java.util.Map;

/**
 * 验签通过后的回调事件。name 为 before_send / after_send / message_recalled / user_state / resolve_user /
 * cs_session / report / friend_changed / group_changed（将来可能增加，不认识的也请应答 {@link ImCallback#ack()}），
 * data 为事件数据（通用 JSON）。去重用的 X-Im-Delivery-Id 请自行从请求头取。
 */
public final class CallbackEvent {
    private final String name;
    private final Map<String, Object> data;

    public CallbackEvent(String name, Map<String, Object> data) {
        this.name = name;
        this.data = data;
    }

    /** 事件名。 */
    public String getName() {
        return name;
    }

    /** 事件数据；请求体里没有或不是对象时为空 Map。 */
    public Map<String, Object> getData() {
        return data;
    }
}
