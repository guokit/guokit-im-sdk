// 对应 Dart：flutter/lib/src/push.dart、push_pending_io.dart、push_pending_stub.dart
//
// 离线推送：通知参数解析，与登出时没解绑掉的设备的本地记录。登记与补登记逻辑在门面里（GuokitIM.swift）。
//
// 与 Dart 的不可直译处（对外行为一致）：
// - `tryParse` 收 `Any?`：iOS 推送回调给的是 `[AnyHashable: Any]`（userInfo）或 JSON 字符串，也接 `[String: Any]`、`JSONValue`。
//   Dart 的字符串插值 `'${v}'` 照 Dart 的口径转字符串（整数不带小数点、布尔为 true / false）。
// - Dart 的 record `PendingUnbind` 改成 final class：门面要按「是不是同一条」判断（Dart 的 `identical`）。
// - 本地记录照 io 平台：`Application Support/guokit_im_push_pending.json`，同步读写（文件很小）。
//   目录可注入（测试传临时目录，免得写进本机真实目录）；Dart 测试里取不到目录、读写失败被吞掉，效果等同只用内存。
import Foundation

/// IM 离线推送通知附带的跳转参数（接入文档 §5.20）。
public struct ImPushPayload: Sendable, Equatable {
    /// 会话号。
    public let conversationId: Int

    /// `c2c` / `group` / `service`，同 `ImConversation.type`。
    public let type: String

    /// 单聊与客服：对方 user_id（客服为 `@cs` 或 `@cs:<主体标识>`）。
    public let peer: String?

    /// 群聊：群号。
    public let groupId: String?

    public init(conversationId: Int, type: String, peer: String? = nil, groupId: String? = nil) {
        self.conversationId = conversationId
        self.type = type
        self.peer = peer
        self.groupId = groupId
    }

    /// 解析推送插件给的通知参数：字典或 JSON 字符串都接（阿里云推送在不同平台给的不一样），
    /// 也可以直接传回调里的整条消息（参数在它的 `extras` 里）。
    /// 不是 IM 的通知（没有 `im=1`）或缺会话号返回 nil。
    public static func tryParse(_ extras: Any?) -> ImPushPayload? {
        var data = decode(extras)
        if let m = data as? [String: Any], m["im"] == nil {
            data = decode(present(m["extras"]) ?? present(m["Extras"]) ?? m["extra"])
        }
        guard let d = data as? [String: Any] else { return nil }
        if interp(d["im"]) != "1" { return nil }
        guard let id = Int(interp(d["conversation_id"])), id > 0 else { return nil }
        func str(_ key: String) -> String? {
            if let v = d[key] as? String, !v.isEmpty { return v }
            return nil
        }
        return ImPushPayload(
            conversationId: id,
            type: str("conv_type") ?? "c2c",
            peer: str("peer"),
            groupId: str("group_id"))
    }

    /// Dart 的 `??` 只跳过 null：NSNull 与缺省都算 null。
    private static func present(_ v: Any?) -> Any? {
        if v == nil || v is NSNull { return nil }
        return v
    }

    /// 字符串按 JSON 解，解不了为 nil；字典统一成 `[String: Any]`；其余原样。
    private static func decode(_ v: Any?) -> Any? {
        switch v {
        case let s as String:
            guard let d = s.data(using: .utf8) else { return nil }
            return normalize(try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]))
        default:
            return normalize(v)
        }
    }

    private static func normalize(_ v: Any?) -> Any? {
        switch v {
        case let j as JSONValue:
            return normalize(j.toAny())
        case let m as [String: Any]:
            return m
        case let m as [AnyHashable: Any]:
            var out: [String: Any] = [:]
            for (k, x) in m { out["\(k)"] = x }
            return out
        default:
            return v
        }
    }

    /// Dart 的 `'${v ?? ''}'`。
    private static func interp(_ v: Any?) -> String {
        switch v {
        case nil, is NSNull:
            return ""
        case let s as String:
            return s
        case let n as NSNumber:
            if CFGetTypeID(n as CFTypeRef) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            if CFNumberIsFloatType(n as CFNumber) {
                let d = n.doubleValue
                // Dart 的 double 插值总带小数点（12.0），int.tryParse 解不了。
                return d == d.rounded() && abs(d) < 9.0e15 ? "\(Int(d)).0" : "\(d)"
            }
            return n.stringValue
        default:
            return "\(v!)"
        }
    }
}

/// 推送设备（`registerPushDevice` 交来的），登出后仍保留：下次登录连上后自动登记。
/// 用引用判断是不是同一次交来的（Dart 的 `identical`）。
final class ImPushDevice: Sendable {
    let deviceId: String
    let platform: String
    let appVersion: String?

    init(deviceId: String, platform: String, appVersion: String?) {
        self.deviceId = deviceId
        self.platform = platform
        self.appVersion = appVersion
    }
}

/// 登出时没解绑掉的设备：设备号与当时的令牌。
final class PendingUnbind: Sendable {
    let deviceId: String
    let token: String

    init(deviceId: String, token: String) {
        self.deviceId = deviceId
        self.token = token
    }
}

/// 「未解绑记录」的本地文件，App 被杀后下次启动还能补发解绑。
struct PushPendingFile: Sendable {
    /// 存放目录，默认 `Application Support`。
    let directory: @Sendable () throws -> URL

    init(directory: (@Sendable () throws -> URL)? = nil) {
        self.directory = directory ?? {
            try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        }
    }

    private func file() throws -> URL {
        try directory().appendingPathComponent("guokit_im_push_pending.json")
    }

    /// 读本地记录；没有、损坏或取不到目录都返回 nil。
    func read() -> PendingUnbind? {
        guard let url = try? file(),
              let raw = try? Data(contentsOf: url), !raw.isEmpty,
              let m = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
        else { return nil }
        let d = Self.text(m["device_id"]), t = Self.text(m["token"])
        if d.isEmpty || t.isEmpty { return nil }
        return PendingUnbind(deviceId: d, token: t)
    }

    /// 写本地记录，nil 为删除。失败忽略：内存里还有一份，只是 App 被杀后补不了。
    func write(_ p: PendingUnbind?) {
        guard let url = try? file() else { return }
        guard let p else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["device_id": p.deviceId, "token": p.token])
        else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Dart 的 `'${m[k] ?? ''}'`，这里两个字段只会是字符串。
    private static func text(_ v: Any?) -> String {
        switch v {
        case nil, is NSNull: return ""
        case let s as String: return s
        default: return "\(v!)"
        }
    }
}
