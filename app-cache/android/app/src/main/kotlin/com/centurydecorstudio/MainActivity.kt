package com.centurydecorstudio

import android.annotation.TargetApi
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.core.content.IntentCompat
import com.google.android.gms.auth.api.phone.SmsRetriever
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.common.api.Status
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.IOException

class MainActivity : FlutterActivity() {
    companion object {
        private const val SMS_CONSENT_REQUEST = 2001
        private const val SMS_CHANNEL = "century_ai/sms_consent"
        private const val SMS_TAG = "CenturySmsConsent"
    }

    private var smsChannel: MethodChannel? = null
    private var smsReceiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        smsChannel = MethodChannel(messenger, SMS_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "startListening" -> {
                        startSmsUserConsent(result)
                    }
                    "stopListening" -> {
                        unregisterSmsReceiver()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }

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

    private fun startSmsUserConsent(result: MethodChannel.Result) {
        unregisterSmsReceiver()
        // Paired with timeout = Duration.zero on Android verifyPhoneNumber calls so
        // Firebase Auth does not start its internal SmsRetriever receiver (zzagp),
        // preventing the NPE when User Consent delivers EXTRA_CONSENT_INTENT without EXTRA_SMS_MESSAGE.
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                try {
                    if (intent?.action != SmsRetriever.SMS_RETRIEVED_ACTION) return
                    intent.setExtrasClassLoader(Status::class.java.classLoader)

                    val status = IntentCompat.getParcelableExtra(
                        intent,
                        SmsRetriever.EXTRA_STATUS,
                        Status::class.java,
                    )
                    if (status == null) {
                        Log.w(SMS_TAG, "SMS_RETRIEVED missing EXTRA_STATUS")
                        return
                    }

                    Log.d(SMS_TAG, "SMS_RETRIEVED statusCode=${status.statusCode}")
                    if (status.statusCode == CommonStatusCodes.SUCCESS) {
                        val consentIntent = IntentCompat.getParcelableExtra(
                            intent,
                            SmsRetriever.EXTRA_CONSENT_INTENT,
                            Intent::class.java,
                        )
                        if (consentIntent != null) {
                            unregisterSmsReceiver()
                            if (isFinishing || isDestroyed) {
                                Log.w(SMS_TAG, "Activity finishing/destroyed; skipping consent prompt")
                                return
                            }
                            runOnUiThread {
                                try {
                                    if (!isFinishing && !isDestroyed) {
                                        Log.d(SMS_TAG, "Launching Google SMS consent prompt")
                                        @Suppress("DEPRECATION")
                                        startActivityForResult(consentIntent, SMS_CONSENT_REQUEST)
                                    }
                                } catch (error: Throwable) {
                                    Log.e(SMS_TAG, "Failed to launch SMS consent prompt", error)
                                    unregisterSmsReceiver()
                                }
                            }
                        } else {
                            val message = intent.getStringExtra(SmsRetriever.EXTRA_SMS_MESSAGE)
                            Log.d(SMS_TAG, "SMS_RETRIEVED direct message present=${!message.isNullOrBlank()}")
                            emitOtpFromMessage(message)
                            unregisterSmsReceiver()
                        }
                    } else if (status.statusCode == CommonStatusCodes.TIMEOUT) {
                        Log.d(SMS_TAG, "SMS consent listener timed out")
                        unregisterSmsReceiver()
                    } else {
                        unregisterSmsReceiver()
                    }
                } catch (error: Throwable) {
                    Log.e(SMS_TAG, "Error handling SMS_RETRIEVED broadcast", error)
                    unregisterSmsReceiver()
                }
            }
        }
        smsReceiver = receiver
        try {
            val filter = IntentFilter(SmsRetriever.SMS_RETRIEVED_ACTION)
            ContextCompat.registerReceiver(
                this,
                receiver,
                filter,
                SmsRetriever.SEND_PERMISSION,
                null,
                ContextCompat.RECEIVER_EXPORTED,
            )

            SmsRetriever.getClient(this)
                .startSmsUserConsent(null)
                .addOnSuccessListener {
                    Log.d(SMS_TAG, "startSmsUserConsent registered")
                    result.success(true)
                }
                .addOnFailureListener { error ->
                    Log.e(SMS_TAG, "startSmsUserConsent failed", error)
                    unregisterSmsReceiver()
                    result.success(false)
                }
        } catch (error: Throwable) {
            Log.e(SMS_TAG, "Exception starting SMS user consent", error)
            unregisterSmsReceiver()
            result.success(false)
        }
    }

    private fun unregisterSmsReceiver() {
        val receiver = smsReceiver ?: return
        smsReceiver = null
        try {
            unregisterReceiver(receiver)
        } catch (_: Throwable) {
            // Already unregistered or receiver not registered
        }
    }

    private fun emitOtpFromMessage(message: String?) {
        if (message.isNullOrBlank()) return
        val match = Regex("""\b(\d{6})\b""").find(message) ?: Regex("""(\d{6})""").find(message)
        val code = match?.groupValues?.getOrNull(1) ?: return
        runOnUiThread {
            try {
                smsChannel?.invokeMethod("onOtpReceived", code)
            } catch (_: Throwable) {
                // Ignore if engine is detached
            }
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == SMS_CONSENT_REQUEST) {
            try {
                Log.d(SMS_TAG, "SMS consent activity resultCode=$resultCode hasData=${data != null}")
                if (resultCode == Activity.RESULT_OK && data != null) {
                    val message = data.getStringExtra(SmsRetriever.EXTRA_SMS_MESSAGE)
                    emitOtpFromMessage(message)
                }
            } catch (error: Throwable) {
                Log.e(SMS_TAG, "Error extracting SMS from consent result", error)
            } finally {
                unregisterSmsReceiver()
            }
        }
    }

    override fun onDestroy() {
        unregisterSmsReceiver()
        super.onDestroy()
    }
}
