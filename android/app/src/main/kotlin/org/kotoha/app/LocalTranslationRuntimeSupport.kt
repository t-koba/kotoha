package org.kotoha.app

import android.os.Build
import android.os.Process

/** Availability boundary shared by the UI probe and native translation entry point. */
internal object LocalTranslationRuntimeSupport {
    private const val MINIMUM_API = 35
    private val supportedAbis = setOf("arm64-v8a", "x86_64")

    fun supports(apiLevel: Int, is64BitProcess: Boolean, primaryAbi: String?): Boolean =
        apiLevel >= MINIMUM_API && is64BitProcess && primaryAbi in supportedAbis

    fun currentDevice(): Boolean {
        if (Build.VERSION.SDK_INT < MINIMUM_API) return false
        return supports(
            Build.VERSION.SDK_INT,
            Process.is64Bit(),
            Build.SUPPORTED_ABIS.firstOrNull(),
        )
    }
}
