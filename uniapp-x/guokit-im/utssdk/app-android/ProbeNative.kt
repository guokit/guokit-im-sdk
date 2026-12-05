package uts.sdk.modules.guokitIm

import io.github.guokit.im.GuokitIMInfo

object ProbeNative {
    fun info(): String = "android sdk=" + GuokitIMInfo.VERSION + " okhttp=" + okhttp3.OkHttp.VERSION
}
