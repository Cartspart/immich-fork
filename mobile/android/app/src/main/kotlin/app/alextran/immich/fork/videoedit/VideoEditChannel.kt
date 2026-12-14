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
  @Volatile private var cancelCopy = false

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
      "trimCopy" -> trimCopy(call, result)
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

  /**
   * Lossless trim: the compressed video and audio are copied sample by sample, nothing is decoded or re-encoded, so no
   * quality is lost and the size follows the kept time. The start snaps back to the keyframe at or before it (the result
   * starts up to a second or two earlier); the end is exact to the frame. Fails (and Dart then asks) when the file's
   * codecs or container cannot be written to MP4 this way.
   */
  private fun trimCopy(call: MethodCall, result: MethodChannel.Result) {
    val input = call.argument<String>("input")!!
    val output = call.argument<String>("output")!!
    val startUs = (call.argument<Number>("startMs") ?: 0).toLong() * 1000
    val endMs = (call.argument<Number>("endMs") ?: -1).toLong()
    val endUs = if (endMs > 0) endMs * 1000 else Long.MAX_VALUE
    cancelCopy = false
    io.execute {
      try {
        val actualStartUs = copyTrim(input, output, startUs, endUs)
        main.post {
          result.success(mapOf("sizeBytes" to File(output).length(), "videoProcess" to 2, "startMs" to actualStartUs / 1000))
        }
      } catch (t: Throwable) {
        File(output).delete()
        main.post { result.error("copy_failed", t.message ?: t.javaClass.simpleName, null) }
      }
    }
  }

  private fun copyTrim(input: String, output: String, startUs: Long, endUs: Long): Long {
    val ex = android.media.MediaExtractor()
    val retr = MediaMetadataRetriever()
    var muxer: android.media.MediaMuxer? = null
    var started = false
    try {
      ex.setDataSource(input)
      retr.setDataSource(input)
      muxer = android.media.MediaMuxer(output, android.media.MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
      val map = HashMap<Int, Int>()
      var videoTrack = -1
      var maxBuf = 1 shl 20
      var durationUs = (retr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L) * 1000
      for (i in 0 until ex.trackCount) {
        val f = ex.getTrackFormat(i)
        val mime = f.getString(android.media.MediaFormat.KEY_MIME) ?: continue
        if (mime.startsWith("video/") || mime.startsWith("audio/")) {
          ex.selectTrack(i)
          map[i] = muxer.addTrack(f)
          if (mime.startsWith("video/") && videoTrack < 0) videoTrack = i
          if (f.containsKey(android.media.MediaFormat.KEY_MAX_INPUT_SIZE)) {
            maxBuf = maxOf(maxBuf, f.getInteger(android.media.MediaFormat.KEY_MAX_INPUT_SIZE))
          }
        }
      }
      if (videoTrack < 0) error("No video track")
      (retr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull())?.let { muxer.setOrientationHint(it) }
      // Embedded location (ISO 6709, e.g. +12.3456-123.4567/), when the file has one.
      retr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_LOCATION)?.let { loc ->
        Regex("([+-]\\d+\\.?\\d*)([+-]\\d+\\.?\\d*)").find(loc)?.let {
          try { muxer.setLocation(it.groupValues[1].toFloat(), it.groupValues[2].toFloat()) } catch (_: Throwable) {}
        }
      }

      // The keyframe at or before the start, found with the video track alone.
      for (i in map.keys) if (i != videoTrack) ex.unselectTrack(i)
      ex.seekTo(startUs, android.media.MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
      val base = maxOf(0L, ex.sampleTime)
      for (i in map.keys) if (i != videoTrack) ex.selectTrack(i)
      ex.seekTo(base, android.media.MediaExtractor.SEEK_TO_PREVIOUS_SYNC)

      muxer.start()
      started = true
      var buf = java.nio.ByteBuffer.allocate(maxBuf)
      val info = android.media.MediaCodec.BufferInfo()
      var lastReported = -1
      // endUs is Long.MAX_VALUE when only the start is trimmed; adding to it would overflow and stop the copy at once.
      val stopAfterUs = if (endUs > Long.MAX_VALUE - 1_000_000L) Long.MAX_VALUE else endUs + 1_000_000L
      var videoSamples = 0
      var lastVideoUs = 0L
      while (true) {
        if (cancelCopy) error("Cancelled")
        val idx = ex.sampleTrackIndex
        if (idx < 0) break
        val t = ex.sampleTime
        if (t > stopAfterUs) break
        if (t in base..endUs) {
          val size = ex.sampleSize.toInt()
          if (size > buf.capacity()) buf = java.nio.ByteBuffer.allocate(size)
          buf.clear()
          val n = ex.readSampleData(buf, 0)
          if (n < 0) break
          val key = if (ex.sampleFlags and android.media.MediaExtractor.SAMPLE_FLAG_SYNC != 0) android.media.MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
          info.set(0, n, t - base, key)
          muxer.writeSampleData(map[idx]!!, buf, info)
          if (idx == videoTrack) {
            videoSamples++
            lastVideoUs = maxOf(lastVideoUs, t - base)
          }
          val total = minOf(endUs, durationUs) - base
          if (total > 0) {
            val pct = ((t - base) * 100 / total).toInt().coerceIn(0, 99)
            if (pct != lastReported) {
              lastReported = pct
              main.post { channel.invokeMethod("progress", pct) }
            }
          }
        }
        ex.advance()
      }
      // Never hand back a file that is cut short or empty: better to fail and let Dart ask about re-encoding.
      val wanted = minOf(endUs, durationUs) - base
      if (videoSamples == 0 || (wanted > 3_000_000L && lastVideoUs < wanted - 3_000_000L)) {
        error("The copy stopped early (${lastVideoUs / 1000}s of ${wanted / 1000}s)")
      }
      return base
    } finally {
      try { if (started) muxer?.stop() } catch (_: Throwable) {}
      try { muxer?.release() } catch (_: Throwable) {}
      ex.release()
      retr.release()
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
    cancelCopy = true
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
