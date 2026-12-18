package app.alextran.immich.fork.privacy

import android.app.Activity
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

// FORK(recents-guard): hides the app's picture in the task switcher (recent apps) while the locked folder is open.
// Screenshots stay allowed (this is not FLAG_SECURE). See mobile/lib/fork/privacy/.
object PrivacyChannel {
  private const val CHANNEL = "fork.privacy/recents"

  fun setUp(activity: Activity, messenger: BinaryMessenger) {
    MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
      if (call.method != "hideInRecents") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      val hide = call.argument<Boolean>("hide") ?: false
      // Android 13+ only. Older versions return false and the Dart side covers the screen instead.
      if (Build.VERSION.SDK_INT >= 33) {
        try {
          activity.setRecentsScreenshotEnabled(!hide)
          result.success(true)
        } catch (_: Throwable) {
          result.success(false)
        }
      } else {
        result.success(false)
      }
    }
  }
}
