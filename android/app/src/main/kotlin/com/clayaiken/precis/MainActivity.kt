package com.clayaiken.precis

import android.Manifest
import android.app.Application
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Makes Google's alert service ready whenever the app's process starts, an arriving alert included. */
class PrecisApp : Application() {
    override fun onCreate() {
        super.onCreate()
        Alerts.ready(this)
    }
}

/**
 * The app's one screen, and the few things only Android can do for it:
 * keep secrets locked, and handle alerts.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var askResult: MethodChannel.Result? = null
    private var soundResult: MethodChannel.Result? = null

    /** The email whose alert was tapped, until the app asks for it. */
    private var opened: String? = null

    /** Something shared from another app, until the app asks for it. */
    private var shared: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        opened = target(intent)
        if (intent?.getBooleanExtra(Shared.EXTRA, false) == true) shared = Shared.take() ?: shared
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "precis/android").also { it.setMethodCallHandler(::handle) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra(Shared.EXTRA, false)) {
            val json = Shared.take() ?: return
            shared = json
            // Handed over at once when the app is listening; kept for it to ask for when it is not yet.
            channel?.invokeMethod("shared", json, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (shared === json) shared = null
                }

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {}

                override fun notImplemented() {}
            })
            return
        }
        val mid = target(intent) ?: return
        opened = mid
        channel?.invokeMethod("opened", mid)
    }

    /** What a tapped alert opens: an email by its Message-ID, or a page ("page:today" is the Précis page). */
    private fun target(intent: Intent?): String? =
        intent?.getStringExtra("page")?.takeIf { it.isNotEmpty() }?.let { "page:$it" } ?: intent?.getStringExtra("mid")?.takeIf { it.isNotEmpty() }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val app = applicationContext
        try {
            when (call.method) {
                "vaultRead" -> result.success(Vault.read(app, call.argument<String>("key")!!))
                "vaultWrite" -> {
                    Vault.write(app, call.argument<String>("key")!!, call.argument<String>("value")!!)
                    result.success(null)
                }
                "vaultDelete" -> {
                    Vault.delete(app, call.argument<String>("key")!!)
                    result.success(null)
                }
                "alertsAllowed" -> result.success(NotificationManagerCompat.from(app).areNotificationsEnabled())
                "alertsAsk" -> askForAlerts(result)
                "alertsStart" -> {
                    val settings = call.argument<Map<String, String>>("app") ?: emptyMap()
                    Alerts.start(app, settings, call.argument<String>("helper") ?: "") { token -> runOnUiThread { result.success(token) } }
                }
                "alertsStop" -> {
                    Alerts.stop(app)
                    result.success(null)
                }
                "alertsRing" -> {
                    Alerts.setRing(app, call.argument<Boolean>("ring") ?: true)
                    result.success(null)
                }
                "alertsClock" -> {
                    Alerts.setClock24(app, call.argument<Boolean>("h24") ?: false)
                    result.success(null)
                }
                "alertsKinds" -> {
                    Alerts.setKinds(app, call.argument<String>("kinds") ?: "{}")
                    result.success(null)
                }
                "alertsPickSound" -> pickSound(call.argument<String>("current") ?: "", result)
                "alertsWaiting" -> result.success(Alerts.waiting(app))
                "alertsClearWaiting" -> {
                    Alerts.clearWaiting(app)
                    result.success(null)
                }
                "alertsClearShown" -> {
                    NotificationManagerCompat.from(app).cancelAll()
                    result.success(null)
                }
                "playSent" -> {
                    // Précis's own short sound for "your message has gone".
                    val player = android.media.MediaPlayer.create(
                        app,
                        R.raw.sent,
                        android.media.AudioAttributes.Builder()
                            .setUsage(android.media.AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                            .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build(),
                        (app.getSystemService(android.content.Context.AUDIO_SERVICE) as android.media.AudioManager).generateAudioSessionId()
                    )
                    player?.setOnCompletionListener { it.release() }
                    player?.start()
                    result.success(null)
                }
                "wallColors" -> result.success(Look.colors(this))
                "openCalendarEvent" -> {
                    // An event's own address, opened in the Google Calendar app;
                    // without the app, in whatever opens web links.
                    val link = android.net.Uri.parse(call.argument<String>("link")!!)
                    val view = Intent(Intent.ACTION_VIEW, link)
                    val ok = try {
                        startActivity(Intent(view).setPackage("com.google.android.calendar"))
                        true
                    } catch (e: android.content.ActivityNotFoundException) {
                        try {
                            startActivity(view)
                            true
                        } catch (e2: android.content.ActivityNotFoundException) {
                            false
                        }
                    }
                    result.success(ok)
                }
                "openFile" -> result.success(
                    Files.open(this, call.argument<String>("path")!!, call.argument<String>("name") ?: "", call.argument<String>("mime") ?: "")
                )
                "saveToDownloads" -> {
                    // Copying a big file takes a moment: not on the screen's own thread.
                    val path = call.argument<String>("path")!!
                    val name = call.argument<String>("name") ?: File(path).name
                    val mime = call.argument<String>("mime") ?: ""
                    Thread {
                        val saved = try {
                            Files.saveToDownloads(app, path, name, mime)
                        } catch (e: Exception) {
                            null
                        }
                        runOnUiThread { result.success(saved) }
                    }.start()
                }
                "takeShared" -> {
                    result.success(shared)
                    shared = null
                }
                "takeOpened" -> {
                    result.success(opened)
                    opened = null
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("precis", e.message, null)
        }
    }

    /** The phone's own list of alert sounds, to pick one for a kind of alert. */
    private fun pickSound(current: String, result: MethodChannel.Result) {
        soundResult?.success(null)
        soundResult = result
        val usual = android.provider.Settings.System.DEFAULT_NOTIFICATION_URI
        val pick = Intent(android.media.RingtoneManager.ACTION_RINGTONE_PICKER).apply {
            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_TYPE, android.media.RingtoneManager.TYPE_NOTIFICATION)
            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_TITLE, "Alert sound")
            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_SHOW_DEFAULT, true)
            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, false)
            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_DEFAULT_URI, usual)
            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_EXISTING_URI, if (current.isEmpty()) usual else android.net.Uri.parse(current))
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(pick, 4712)
        } catch (e: Exception) {
            soundResult = null
            result.success(null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 4712) return
        val result = soundResult ?: return
        soundResult = null
        if (resultCode != android.app.Activity.RESULT_OK) {
            result.success(null)
            return
        }
        @Suppress("DEPRECATION")
        val uri: android.net.Uri? = data?.getParcelableExtra(android.media.RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
        if (uri == null || uri == android.provider.Settings.System.DEFAULT_NOTIFICATION_URI) {
            // The phone's usual sound.
            result.success(mapOf("sound" to "", "name" to ""))
            return
        }
        val name = try {
            android.media.RingtoneManager.getRingtone(this, uri)?.getTitle(this) ?: ""
        } catch (e: Exception) {
            ""
        }
        result.success(mapOf("sound" to uri.toString(), "name" to name))
    }

    /** Android 13 and later ask the owner before an app may show alerts. */
    private fun askForAlerts(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 33 || ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
            result.success(NotificationManagerCompat.from(this).areNotificationsEnabled())
            return
        }
        askResult?.success(false)
        askResult = result
        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 4711)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != 4711) return
        askResult?.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
        askResult = null
    }
}
