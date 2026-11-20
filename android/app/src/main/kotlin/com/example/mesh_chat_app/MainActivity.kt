package com.example.mesh_chat_app

import android.content.Context
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {

    /** The engine already existed when this activity was created. */
    private var attachedToWarmEngine = false

    override fun onCreate(savedInstanceState: Bundle?) {
        attachedToWarmEngine = MeshEngine.isRunning
        super.onCreate(savedInstanceState)
        // A notification tapped after the activity was closed (but the mesh
        // kept running) creates a new activity for the running engine. The
        // notifications plugin only reports taps via onNewIntent in that
        // case, so forward the launch intent to the plugins.
        if (attachedToWarmEngine && savedInstanceState == null) {
            flutterEngine?.activityControlSurface?.onNewIntent(intent)
        }
    }

    /** One engine per process, shared by all activity instances. */
    override fun provideFlutterEngine(context: Context): FlutterEngine =
        MeshEngine.get(context)

    /** Keep Dart (mesh, relaying, notifications) running without the UI. */
    override fun shouldDestroyEngineWithHost(): Boolean = false
}
