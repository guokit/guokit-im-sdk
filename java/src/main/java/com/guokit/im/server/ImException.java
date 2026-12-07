package com.guokit.im.server;

/**
 * IM 调用失败。{@link #getErrorCode()} 为：服务端错误码（如 {@code IM_USER_NOT_FOUND}）、
 * {@code NETWORK}（连不上 / 超时，HTTP 状态 0，{@link #getCause()} 是原错误）、
 * {@code INTERNAL}（响应不是合法的 JSON 响应包）或 {@code CALLBACK_INVALID}（回调验签失败）。
 */
public class ImException extends RuntimeException {
    private static final long serialVersionUID = 1L;

    private final String errorCode;
    private final int httpStatus;

    public ImException(String errorCode, String message) {
        this(errorCode, message, 0, null);
    }

    public ImException(String errorCode, String message, int httpStatus, Throwable cause) {
        super(message, cause);
        this.errorCode = errorCode;
        this.httpStatus = httpStatus;
    }

    /** 错误码：服务端错误码，或 NETWORK / INTERNAL / CALLBACK_INVALID。 */
    public String getErrorCode() {
        return errorCode;
    }

    /** HTTP 状态码；网络错误与回调验签失败为 0。业务错误多数是 200，以错误码为准。 */
    public int getHttpStatus() {
        return httpStatus;
    }
}
