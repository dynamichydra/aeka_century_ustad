package com.centurydecorstudio

import android.annotation.TargetApi
import android.content.ContentValues
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.IOException

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val galleryChannel = MethodChannel(
            messenger,
            "century_ai/design_gallery",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        )

        galleryChannel.setMethodCallHandler { call, result ->
            if (call.method != "savePng") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                result.success(false)
                return@setMethodCallHandler
            }
            val name = call.argument<String>("name")
            val bytes = call.argument<ByteArray>("bytes")
            if (name.isNullOrBlank() || bytes == null || bytes.isEmpty()) {
                result.error("invalid_image", "A file name and PNG bytes are required.", null)
                return@setMethodCallHandler
            }
            try {
                saveToGallery(name, bytes)
                result.success(true)
            } catch (error: Exception) {
                result.error("gallery_save_failed", error.message, null)
            }
        }
    }

    @TargetApi(Build.VERSION_CODES.Q)
    private fun saveToGallery(name: String, bytes: ByteArray) {
        val resolver = applicationContext.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/Century Decor Studio")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val collection = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val image = resolver.insert(collection, values)
            ?: throw IOException("Could not create the gallery image.")
        try {
            val output = resolver.openOutputStream(image)
                ?: throw IOException("Could not open the gallery image.")
            output.use { it.write(bytes) }
            val published = ContentValues().apply {
                put(MediaStore.Images.Media.IS_PENDING, 0)
            }
            if (resolver.update(image, published, null, null) != 1) {
                throw IOException("Could not publish the gallery image.")
            }
        } catch (error: Exception) {
            try {
                resolver.delete(image, null, null)
            } catch (cleanupError: Exception) {
                error.addSuppressed(cleanupError)
            }
            throw error
        }
    }
}
