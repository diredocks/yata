package top.clickfling.yata

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import top.clickfling.yata.sync.BackgroundSyncChannel
import top.clickfling.yata.widget.WidgetSyncChannel

class MainActivity : FlutterActivity() {
    private var widgetSyncChannel: WidgetSyncChannel? = null
    private var backgroundSyncChannel: BackgroundSyncChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        detachChannels()
        widgetSyncChannel = WidgetSyncChannel().also { it.attach(flutterEngine) }
        backgroundSyncChannel = BackgroundSyncChannel(this).also { it.attach(flutterEngine) }
    }

    override fun onResume() {
        super.onResume()
        widgetSyncChannel?.setForeground(true)
    }

    override fun onPause() {
        widgetSyncChannel?.setForeground(false)
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        detachChannels()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        detachChannels()
        super.onDestroy()
    }

    private fun detachChannels() {
        widgetSyncChannel?.detach()
        widgetSyncChannel = null
        backgroundSyncChannel?.detach()
        backgroundSyncChannel = null
    }
}
