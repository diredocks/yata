package top.clickfling.systemfont

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

class SystemFontPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "top.clickfling.system_font"

        private val resolver: SystemFontResolver by lazy { SystemFontResolver() }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var executor: ExecutorService? = null

    @Volatile
    private var attached = false
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = true
        executor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "system-font-resolver").apply { isDaemon = true }
        }
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME).apply {
            setMethodCallHandler(this@SystemFontPlugin)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = false
        channel?.setMethodCallHandler(null)
        channel = null
        mainHandler.removeCallbacksAndMessages(null)
        executor?.shutdownNow()
        executor = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getSystemFont" -> getSystemFont(
                lastFingerprint = call.argument<String>("lastFingerprint"),
                result = result,
            )
            else -> result.notImplemented()
        }
    }

    private fun getSystemFont(lastFingerprint: String?, result: MethodChannel.Result) {
        val currentExecutor = executor ?: return
        try {
            currentExecutor.execute {
                val payload = try {
                    resolver.load(lastFingerprint)
                } catch (_: Throwable) {
                    null
                }
                mainHandler.post {
                    if (!attached) return@post
                    result.success(payload?.toMap())
                }
            }
        } catch (_: RejectedExecutionException) {
        }
    }

    private fun SystemFontResolver.Payload.toMap(): Map<String, Any?> = mapOf(
        "changed" to changed,
        "fingerprint" to fingerprint,
        "fallbackFamilies" to fallbackFamilies,
        "regular" to regular,
        "bold" to bold,
        "regularPath" to regularPath,
        "boldPath" to boldPath,
    )
}
