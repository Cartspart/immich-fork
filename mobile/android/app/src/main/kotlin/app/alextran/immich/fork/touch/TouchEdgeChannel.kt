package app.alextran.immich.fork.touch

import android.app.Activity
import android.graphics.Rect
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

// FORK(touch-guard): while a photo selection is dragged, keep Android's edge "back" swipe from stealing the touch.
// Asks the system to exclude a strip at both screen edges around the finger (Android 10+, at most ~200dp high per edge).
object TouchEdgeChannel {
  private const val CHANNEL = "fork.touch/edges"
  private const val EDGE_DP = 48
  private const val HALF_HEIGHT_DP = 100

  fun setUp(activity: Activity, messenger: BinaryMessenger) {
    MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
      if (Build.VERSION.SDK_INT < 29) {
        result.success(null)
        return@setMethodCallHandler
      }
      try {
        val decor = activity.window.decorView
        when (call.method) {
          "exclude" -> {
            val density = activity.resources.displayMetrics.density
            val y = ((call.argument<Double>("y") ?: 0.0) * density).toInt()
            val half = (HALF_HEIGHT_DP * density).toInt()
            val edge = (EDGE_DP * density).toInt()
            val top = (y - half).coerceAtLeast(0)
            val bottom = (y + half).coerceAtMost(decor.height)
            decor.systemGestureExclusionRects = listOf(
              Rect(0, top, edge, bottom),
              Rect(decor.width - edge, top, decor.width, bottom),
            )
          }
          "clear" -> decor.systemGestureExclusionRects = emptyList()
          else -> {
            result.notImplemented()
            return@setMethodCallHandler
          }
        }
        result.success(null)
      } catch (_: Throwable) {
        result.success(null)
      }
    }
  }
}
