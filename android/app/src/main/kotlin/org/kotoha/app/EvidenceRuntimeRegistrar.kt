package org.kotoha.app

import io.flutter.embedding.engine.FlutterEngine

internal object EvidenceRuntimeRegistrar {
    fun register(engine: FlutterEngine) {
        if (!BuildConfig.KOTOHA_EVIDENCE_RUNTIME) return
        if (!engine.plugins.has(EvidenceModelRuntimePlugin::class.java)) {
            engine.plugins.add(EvidenceModelRuntimePlugin())
        }
    }
}
