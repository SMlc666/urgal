package org.urgal.player.preview.native2

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** Generated demo Android host only. Desktop shell is a separate entrypoint. */
class MainActivity : FlutterActivity() {
    private var generated: GeneratedNativePlugin? = null
    private var resumed = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val plugin = GeneratedNativePlugin()
        flutterEngine.plugins.add(plugin)
        generated = plugin
        plugin.onHostResumed(resumed)
        plugin.onHostFocused(hasWindowFocus())
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        generated?.onHostResumed(true)
    }

    override fun onPause() {
        resumed = false
        generated?.onHostResumed(false)
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        if (!hasFocus) generated?.onHostFocused(false)
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) generated?.onHostFocused(true)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        generated?.onHostResumed(false)
        generated?.onHostFocused(false)
        // Removing invokes the plugin's detach barrier before engine teardown.
        generated?.let { flutterEngine.plugins.remove(GeneratedNativePlugin::class.java) }
        generated = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
