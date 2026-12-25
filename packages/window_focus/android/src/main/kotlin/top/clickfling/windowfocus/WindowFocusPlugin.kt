package top.clickfling.windowfocus

import android.app.Activity
import android.view.View
import android.view.ViewTreeObserver
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodChannel

class WindowFocusPlugin :
    FlutterPlugin,
    ActivityAware {

    companion object {
        const val CHANNEL_NAME = "top.clickfling.window_focus"
    }

    private var channel: MethodChannel? = null
    private var attachedDecorView: View? = null
    private var focusListener: ViewTreeObserver.OnWindowFocusChangeListener? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detachListener()
        channel = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        attachListener(binding.activity)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        attachListener(binding.activity)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachListener()
    }

    override fun onDetachedFromActivity() {
        detachListener()
    }

    private fun attachListener(activity: Activity) {
        detachListener()
        val decorView = activity.window?.decorView ?: return
        val listener = ViewTreeObserver.OnWindowFocusChangeListener { hasFocus ->
            if (!hasFocus) return@OnWindowFocusChangeListener
            // Post to the decorView queue so any in-flight HIDE_UNSPECIFIED_WINDOW
            // message from WindowManager settles before Flutter re-checks IME state.
            decorView.post {
                channel?.invokeMethod("windowFocusGained", null)
            }
        }
        decorView.viewTreeObserver.addOnWindowFocusChangeListener(listener)
        attachedDecorView = decorView
        focusListener = listener
    }

    private fun detachListener() {
        val view = attachedDecorView
        val listener = focusListener
        attachedDecorView = null
        focusListener = null
        if (view != null && listener != null) {
            val observer = view.viewTreeObserver
            if (observer.isAlive) {
                observer.removeOnWindowFocusChangeListener(listener)
            }
        }
    }
}
