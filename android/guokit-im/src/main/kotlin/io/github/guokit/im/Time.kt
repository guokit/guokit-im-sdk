// 对应 Dart：flutter/lib/src/time.dart；iOS：Time.swift
//
// 服务端所有时间都是 `YYYY-MM-DD HH:mm:ss`，不带时区，固定东八区（Asia/Shanghai，无夏令时）。
// 不能用系统时区解析：设备不在东八区时就错了。
// minSdk 24 没有 java.time，用 Calendar / SimpleDateFormat 固定时区；
// SimpleDateFormat 非线程安全，每次调用新建。
package io.github.guokit.im

import java.text.SimpleDateFormat
import java.util.Date
import java.util.GregorianCalendar
import java.util.Locale
import java.util.TimeZone

private val cstPattern = Regex("([0-9]{4})-([0-9]{2})-([0-9]{2}) ([0-9]{2}):([0-9]{2}):([0-9]{2})")

// 固定 +8 偏移而不用带历史规则的 "Asia/Shanghai"（1986–1991 曾有夏令时），与 Dart 的固定 8 小时一致。
private const val CST_ID = "GMT+08:00"

/**
 * 把东八区无时区字符串解析成绝对时刻。
 * `"2026-11-20 10:00:00"` → UTC 2026-11-20 02:00:00。格式不对抛 [ImFormatError]。
 */
public fun parseCst(s: String): Date {
    val m = cstPattern.matchEntire(s)
        ?: throw ImFormatError("时间格式应为 YYYY-MM-DD HH:mm:ss", s)
    val g = m.groupValues.drop(1).map { it.toInt() }
    val cal = GregorianCalendar(TimeZone.getTimeZone("UTC"), Locale.ROOT)
    cal.gregorianChange = Date(Long.MIN_VALUE) // 纯公历，与 Dart 一致
    cal.clear()
    // 小时先减 8，负数由日历（lenient）借位到前一天，与 Dart DateTime.utc 一致。
    cal.set(g[0], g[1] - 1, g[2], g[3] - 8, g[4], g[5])
    return cal.time
}

/** 把任意时刻格式化成东八区 `YYYY-MM-DD HH:mm:ss`（秒以下截断）。 */
public fun formatCst(t: Date): String {
    val f = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.ROOT)
    f.timeZone = TimeZone.getTimeZone(CST_ID)
    return f.format(t)
}
