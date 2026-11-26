package app.alextran.immich.fork

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

// FORK(copy-image): puts an image file on the system clipboard. See mobile/lib/fork/copy_image/.
object CopyImageChannel {
  private const val CHANNEL = "fork.copy_image/clipboard"

  /** Must match android:authorities of the <provider> added to AndroidManifest.xml. */
  fun authority(ctx: Context) = "${ctx.packageName}.fork.copy_image"

  fun setUp(ctx: Context, messenger: BinaryMessenger) {
    MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
      if (call.method != "copyImage") {
        result.notImplemented()
        return@setMethodCallHandler
      }
      val path = call.argument<String>("path")
      if (path == null) {
        result.error("bad_args", "path is required", null)
        return@setMethodCallHandler
      }
      try {
        val uri = FileProvider.getUriForFile(ctx, authority(ctx), File(path))
        val clip = ClipData.newUri(ctx.contentResolver, "Image", uri)
        (ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(clip)
        result.success(true)
      } catch (e: Exception) {
        result.error("copy_failed", e.message, null)
      }
    }
  }
}
