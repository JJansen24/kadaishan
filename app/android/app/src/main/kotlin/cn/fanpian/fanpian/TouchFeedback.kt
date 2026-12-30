package cn.fanpian.fanpian

import android.app.Activity
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.util.Log
import android.view.HapticFeedbackConstants
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** 使用系统预设触感。每次操作只请求一次，尊重系统触感强度和静音策略。 */
internal class TouchFeedback(private val activity: Activity, messenger: BinaryMessenger) {
    @Suppress("DEPRECATION")
    private val motor by lazy {
        if (Build.VERSION.SDK_INT >= 31) {
            activity.getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            activity.getSystemService(Vibrator::class.java)
        }
    }

    init {
        MethodChannel(messenger, "cn.fanpian/haptics").setMethodCallHandler { call, result ->
            val confirm = when (call.method) {
                "select" -> false
                "confirm" -> true
                else -> return@setMethodCallHandler result.notImplemented()
            }
            try {
                play(confirm)
                result.success(null)
            } catch (e: RuntimeException) {
                Log.w("FanPianHaptics", "Touch feedback unavailable", e)
                result.error("touch_unavailable", null, null)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun play(confirm: Boolean) {
        val view = activity.window.decorView
        if (!view.isAttachedToWindow || !view.isHapticFeedbackEnabled) return
        val vibrator = motor
        if (Build.VERSION.SDK_INT < 29 || vibrator == null) {
            view.performHapticFeedback(
                if (confirm) HapticFeedbackConstants.VIRTUAL_KEY else HapticFeedbackConstants.KEYBOARD_TAP
            )
            return
        }
        val effect = VibrationEffect.createPredefined(
            if (confirm) VibrationEffect.EFFECT_CLICK else VibrationEffect.EFFECT_TICK
        )
        if (Build.VERSION.SDK_INT >= 33) {
            // Android 13 起由系统根据 USAGE_TOUCH 处理用户设置。
            vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_TOUCH))
        } else {
            if (Settings.System.getInt(activity.contentResolver, Settings.System.HAPTIC_FEEDBACK_ENABLED, 1) == 0) return
            val touch = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            vibrator.vibrate(effect, touch)
        }
    }
}
