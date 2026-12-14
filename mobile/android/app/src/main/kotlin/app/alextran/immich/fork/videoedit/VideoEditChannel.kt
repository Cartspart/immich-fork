package app.alextran.immich.fork.videoedit

import android.content.ContentValues
import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Crop
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * FORK(video-edit): trim and crop a video without needless quality or size loss.
 * Dart side: mobile/lib/fork/video_edit/data/video_edit_channel.dart (method names must match).
 *
 *  - Trim only: no effects, so Media3 copies the compressed stream and re-encodes at most the first GOP.
 *  - Crop: a re-encode with the source codec at a bitrate chosen by Dart (never above the source's).
 *  - Audio is never re-encoded.
 */
@UnstableApi
object VideoEditChannel {
  private const val CHANNEL = "fork.video_edit/control"
  private val main = Handler(Looper.getMainLooper())
  private val io = Executors.newCachedThreadPool { Thread(it, "fork-video-edit-io").apply { isDaemon = true } }

  private lateinit var context: Context
  private lateinit var channel: MethodChannel
  private var transformer: Transformer? = null
  private var progressTick: Runnable? = null

  fun setUp(ctx: Context, messenger: BinaryMessenger) {
    context = ctx.applicationContext
    channel = MethodChannel(messenger, CHANNEL)
    channel.setMethodCallHandler { call, result -> handle(call, result) }
  }

  private fun handle(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "probe" -> async(result) { probe(call.argument<String>("path")!!) }
      "export" -> export(call, result)
      "frameAt" -> async(result) { frameAt(call.argument<String>("path")!!, (call.argument<Number>("ms") ?: 0).toLong(), (call.argument<Number>("maxSide") ?: 960).toInt()) }
      "cancel" -> { cancel(); result.success(null) }
      "saveToGallery" -> async(result) { saveToGallery(call) }
      else -> result.notImplemented()
    }
  }

  private fun async(result: MethodChannel.Result, block: () -> Any?) {
    io.execute {
      try {
        val v = block()
        main.post { result.success(v) }
      } catch (t: Throwable) {
        main.post { result.error("video_edit_error", t.message ?: t.javaClass.simpleName, null) }
      }
    }
  }

  private fun probe(path: String): Map<String, Any?> {
    val r = MediaMetadataRetriever()
    try {
      r.setDataSource(path)
      fun i(k: Int) = r.extractMetadata(k)?.toLongOrNull()
      val rotation = i(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION) ?: 0L
      val w = i(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH) ?: 0L
      val h = i(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT) ?: 0L
      val swap = rotation == 90L || rotation == 270L
      return mapOf(
        "width" to (if (swap) h else w), // as displayed
        "height" to (if (swap) w else h),
        "rotation" to rotation,
        "durationMs" to (i(MediaMetadataRetriever.METADATA_KEY_DURATION) ?: 0L),
        "bitrate" to (i(MediaMetadataRetriever.METADATA_KEY_BITRATE) ?: 0L),
        "mime" to r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE),
        "sizeBytes" to File(path).length(),
        "hasAudio" to (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"),
        // 'yes' is not exposed for HDR before API 33; treat unknown as SDR (Media3 keeps HDR by default anyway).
        "isHdr" to (Build.VERSION.SDK_INT >= 33 &&
          (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_COLOR_TRANSFER)?.toIntOrNull() ?: 0).let { it == 6 || it == 7 }),
      )
    } finally {
      r.release()
    }
  }

  /** Exact frame (closest, not the previous keyframe) as JPEG bytes. */
  private fun frameAt(path: String, ms: Long, maxSide: Int): ByteArray? {
    val r = MediaMetadataRetriever()
    try {
      r.setDataSource(path)
      val us = ms * 1000
      var bmp = r.getFrameAtTime(us, MediaMetadataRetriever.OPTION_CLOSEST) ?: return null
      val big = maxOf(bmp.width, bmp.height)
      if (big > maxSide) {
        val k = maxSide.toFloat() / big
        bmp = android.graphics.Bitmap.createScaledBitmap(bmp, (bmp.width * k).toInt().coerceAtLeast(1), (bmp.height * k).toInt().coerceAtLeast(1), true)
      }
      val out = java.io.ByteArrayOutputStream()
      bmp.compress(android.graphics.Bitmap.CompressFormat.JPEG, 80, out)
      return out.toByteArray()
    } finally {
      r.release()
    }
  }

  private fun export(call: MethodCall, result: MethodChannel.Result) {
    val input = call.argument<String>("input")!!
    val output = call.argument<String>("output")!!
    val startMs = (call.argument<Number>("startMs") ?: 0).toLong()
    val endMs = (call.argument<Number>("endMs") ?: -1).toLong() // -1 = to the end
    val crop = call.argument<List<Double>>("crop") // [l, t, r, b] as 0..1 fractions of the displayed frame
    val bitrate = call.argument<Number>("bitrate")?.toInt()
    val toHevc = call.argument<Boolean>("hevc") == true
    val expectedBytes = (call.argument<Number>("expectedBytes") ?: 0).toLong()

    main.post {
      try {
        cancel()
        File(output).delete()

        val clip = MediaItem.ClippingConfiguration.Builder().setStartPositionMs(startMs)
        if (endMs > 0) clip.setEndPositionMs(endMs)
        val item = MediaItem.Builder().setUri(Uri.fromFile(File(input))).setClippingConfiguration(clip.build()).build()

        val videoEffects = ArrayList<androidx.media3.common.Effect>()
        if (crop != null) {
          // Fractions (top-left origin) to normalized device coordinates (-1..1, bottom-left origin).
          videoEffects.add(Crop((crop[0] * 2 - 1).toFloat(), (crop[2] * 2 - 1).toFloat(), (1 - crop[3] * 2).toFloat(), (1 - crop[1] * 2).toFloat()))
        }
        val edited = EditedMediaItem.Builder(item).setEffects(Effects(emptyList(), videoEffects)).build()

        val builder = Transformer.Builder(context)
          // Only takes effect for trim-only exports (no effects); crop falls back to a normal export.
          .experimentalSetTrimOptimizationEnabled(true)
        if (toHevc) builder.setVideoMimeType(MimeTypes.VIDEO_H265)
        if (bitrate != null && bitrate > 0) {
          builder.setEncoderFactory(
            DefaultEncoderFactory.Builder(context)
              .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(bitrate).build())
              .build(),
          )
        }
        val t = builder.addListener(object : Transformer.Listener {
          override fun onCompleted(composition: Composition, r: ExportResult) {
            stopProgress()
            result.success(
              mapOf(
                "sizeBytes" to File(output).length(),
                "mime" to r.videoMimeType,
                "optimization" to r.optimizationResult,
                "videoProcess" to r.videoConversionProcess,
              ),
            )
          }

          override fun onError(composition: Composition, r: ExportResult, e: ExportException) {
            stopProgress()
            File(output).delete()
            result.error("export_failed", e.message ?: e.errorCodeName, null)
          }
        }).build()
        transformer = t
        t.start(edited, output)
        startProgress(t, File(output), expectedBytes)
      } catch (th: Throwable) {
        result.error("export_failed", th.message ?: th.javaClass.simpleName, null)
      }
    }
  }

  private fun startProgress(t: Transformer, out: File, expectedBytes: Long) {
    val holder = ProgressHolder()
    val tick = object : Runnable {
      override fun run() {
        if (transformer !== t) return
        // Media3's own figure when it has one; otherwise (some trim and optimized paths report none) how much of the
        // expected output size has been written so far.
        var pct = if (t.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) holder.progress else 0
        if (pct <= 0 && expectedBytes > 0) pct = minOf(99L, out.length() * 100 / expectedBytes).toInt()
        if (pct > 0) channel.invokeMethod("progress", pct)
        main.postDelayed(this, 300)
      }
    }
    progressTick = tick
    main.postDelayed(tick, 300)
  }

  private fun stopProgress() {
    progressTick?.let { main.removeCallbacks(it) }
    progressTick = null
    transformer = null
  }

  private fun cancel() {
    transformer?.cancel()
    stopProgress()
  }

  /** Adds the file to the gallery in the same folder as the original, keeping its date taken and favorite state. */
  private fun saveToGallery(call: MethodCall): Map<String, Any?> {
    val path = call.argument<String>("path")!!
    val name = call.argument<String>("displayName")!!
    val relativePath = call.argument<String>("relativePath")
    val dateTakenMs = call.argument<Number>("dateTakenMs")?.toLong()
    val favorite = call.argument<Boolean>("favorite") == true

    val values = ContentValues().apply {
      put(MediaStore.Video.Media.DISPLAY_NAME, name)
      put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
      if (!relativePath.isNullOrEmpty()) put(MediaStore.Video.Media.RELATIVE_PATH, relativePath)
      if (dateTakenMs != null) put(MediaStore.Video.Media.DATE_TAKEN, dateTakenMs)
      if (Build.VERSION.SDK_INT >= 30 && favorite) put(MediaStore.MediaColumns.IS_FAVORITE, 1)
      put(MediaStore.Video.Media.IS_PENDING, 1)
    }
    val resolver = context.contentResolver
    val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values) ?: error("Could not create the gallery entry")
    try {
      resolver.openOutputStream(uri)!!.use { out -> File(path).inputStream().use { it.copyTo(out) } }
      val done = ContentValues().apply {
        put(MediaStore.Video.Media.IS_PENDING, 0)
        if (dateTakenMs != null) put(MediaStore.Video.Media.DATE_TAKEN, dateTakenMs)
      }
      resolver.update(uri, done, null, null)
    } catch (t: Throwable) {
      resolver.delete(uri, null, null)
      throw t
    }
    return mapOf("id" to uri.lastPathSegment, "uri" to uri.toString())
  }
}
