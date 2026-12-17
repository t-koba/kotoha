package org.kotoha.app

import io.flutter.embedding.engine.FlutterEngine

internal object EvidenceRuntimeRegistrar {
    fun register(engine: FlutterEngine) {
        if (!engine.plugins.has(EvidenceModelRuntimePlugin::class.java)) {
            engine.plugins.add(EvidenceModelRuntimePlugin())
        }
    }
}
