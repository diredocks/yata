package top.clickfling.pinnedshortcut

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.text.TextPaint
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import androidx.core.graphics.drawable.DrawableCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

class PinnedShortcutPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "top.clickfling.pinned_shortcut"
    }

    private var applicationContext: Context? = null
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME).apply {
            setMethodCallHandler(this@PinnedShortcutPlugin)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        applicationContext = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val context = applicationContext
        if (context == null) {
            result.success(null)
            return
        }
        when (call.method) {
            "isShortcutSupported" -> {
                result.success(shortcutManagerOrNull(context) != null)
            }
            "isShortcutPinned" -> {
                val shortcutId = call.argument<String>("shortcutId") ?: ""
                result.success(isShortcutPinned(context, shortcutId))
            }
            "pinOrUpdateShortcut" -> {
                val shortcutId = call.argument<String>("shortcutId")
                val label = call.argument<String>("label")
                val launchUri = call.argument<String>("launchUri")
                val launchAction = call.argument<String>("launchAction")
                val colorArgb = call.argument<Number>("colorArgb")?.toInt() ?: 0xFF2564CF.toInt()
                val emoji = call.argument<String>("emoji")
                val iconName = call.argument<String>("iconName")
                if (shortcutId.isNullOrEmpty() || label.isNullOrEmpty() || launchUri.isNullOrEmpty()) {
                    result.error(
                        "INVALID_ARGS",
                        "shortcutId, label, and launchUri are required",
                        null,
                    )
                    return
                }
                result.success(
                    pinOrUpdateShortcut(
                        context = context,
                        shortcutId = shortcutId,
                        label = label,
                        launchUri = launchUri,
                        launchAction = launchAction,
                        colorArgb = colorArgb,
                        emoji = emoji,
                        iconName = iconName,
                    ),
                )
            }
            else -> result.notImplemented()
        }
    }

    private fun shortcutManagerOrNull(context: Context): ShortcutManager? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        val manager = context.getSystemService(Context.SHORTCUT_SERVICE) as? ShortcutManager
            ?: return null
        return if (manager.isRequestPinShortcutSupported) manager else null
    }

    private fun isShortcutPinned(context: Context, shortcutId: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || shortcutId.isEmpty()) return false
        val manager = shortcutManagerOrNull(context) ?: return false
        return manager.pinnedShortcuts.any { it.id == shortcutId }
    }

    private fun pinOrUpdateShortcut(
        context: Context,
        shortcutId: String,
        label: String,
        launchUri: String,
        launchAction: String?,
        colorArgb: Int,
        emoji: String?,
        iconName: String?,
    ): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        val manager = shortcutManagerOrNull(context) ?: return null
        val component = context.packageManager
            .getLaunchIntentForPackage(context.packageName)
            ?.component ?: return null
        val launchIntent = Intent().apply {
            this.component = component
            action = launchAction?.takeIf { it.isNotEmpty() } ?: Intent.ACTION_VIEW
            data = Uri.parse(launchUri)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val bitmap = buildShortcutBitmap(context, colorArgb, emoji, iconName)
        val shortcutInfo = ShortcutInfo.Builder(context, shortcutId)
            .setShortLabel(label)
            .setLongLabel(label)
            .setIcon(Icon.createWithBitmap(bitmap))
            .setIntent(launchIntent)
            .build()

        return if (manager.pinnedShortcuts.any { it.id == shortcutId }) {
            manager.updateShortcuts(listOf(shortcutInfo))
            "updated"
        } else {
            manager.requestPinShortcut(shortcutInfo, null)
            "requested"
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun buildShortcutBitmap(
        context: Context,
        colorArgb: Int,
        emoji: String?,
        iconName: String?,
    ): Bitmap {
        val density = context.resources.displayMetrics.density
        val sizePx = (48f * density).roundToInt().coerceAtLeast(96)
        val bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)

        val circlePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = colorArgb or (0xFF shl 24)
            style = Paint.Style.FILL
        }
        val radius = sizePx / 2f
        canvas.drawCircle(radius, radius, radius, circlePaint)

        if (!emoji.isNullOrEmpty()) {
            val textPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.WHITE
                textSize = sizePx * 0.46f
                textAlign = Paint.Align.CENTER
            }
            val fm = textPaint.fontMetrics
            val baseline = radius - (fm.ascent + fm.descent) / 2f
            canvas.drawText(emoji, radius, baseline, textPaint)
            return bitmap
        }

        if (!iconName.isNullOrEmpty()) {
            val iconRes = context.resources.getIdentifier(iconName, "drawable", context.packageName)
            if (iconRes != 0) {
                val drawable = ContextCompat.getDrawable(context, iconRes)?.mutate()
                if (drawable != null) {
                    DrawableCompat.setTint(drawable, Color.WHITE)
                    val inset = (sizePx * 0.25f).roundToInt()
                    drawable.setBounds(inset, inset, sizePx - inset, sizePx - inset)
                    drawable.draw(canvas)
                }
            }
        }
        return bitmap
    }
}
