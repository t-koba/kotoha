package org.kotoha.app

import android.test.AndroidTestCase

class LocalTranslationRuntimeSupportTest : AndroidTestCase() {
    fun testRouteRequiresSupportedApiAnd64BitRuntimeAbi() {
        assertTrue(LocalTranslationRuntimeSupport.supports(35, true, "arm64-v8a"))
        assertTrue(LocalTranslationRuntimeSupport.supports(35, true, "x86_64"))
        assertTrue(LocalTranslationRuntimeSupport.supports(36, true, "arm64-v8a"))
        assertFalse(LocalTranslationRuntimeSupport.supports(34, true, "arm64-v8a"))
        assertFalse(LocalTranslationRuntimeSupport.supports(35, false, "arm64-v8a"))
        assertFalse(LocalTranslationRuntimeSupport.supports(35, true, "armeabi-v7a"))
        assertFalse(LocalTranslationRuntimeSupport.supports(35, true, null))
    }
}
