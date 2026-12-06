package io.github.guokit.im

import org.junit.Assert.assertEquals
import org.junit.Test

class SmokeTest {
    @Test
    fun version() {
        assertEquals("0.30.0", GuokitIMInfo.VERSION)
    }
}
