package org.kotoha.app

import io.flutter.embedding.engine.FlutterEngine

internal object LocalTranslationRuntimeRegistrar {
    fun register(engine: FlutterEngine) {
        if (!engine.plugins.has(LocalTranslationRuntimePlugin::class.java)) {
            engine.plugins.add(LocalTranslationRuntimePlugin())
        }
    }
}
