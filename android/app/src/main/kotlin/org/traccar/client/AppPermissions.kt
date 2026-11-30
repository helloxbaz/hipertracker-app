package org.traccar.client

import android.Manifest
import android.app.Activity
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.google.android.gms.common.api.ResolvableApiException
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.LocationSettingsRequest
import com.google.android.gms.location.Priority
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The step-by-step permission setup. Each request shows Android's own "Allow" dialog where Android has one.
 * Where it can't (the user blocked it, or "Allow all the time" on Android 11+, battery, alarm pop-ups) it opens
 * the exact settings page instead. Replies: "granted", "denied", "settings" (a settings page was opened).
 */
class AppPermissions(private val activity: Activity) {

    companion object {
        const val REQ_PERM = 7301
        const val REQ_GPS = 7302
    }

    private var pending: MethodChannel.Result? = null
    private var pendingKind = ""
    private var pendingPerms: Array<String> = emptyArray()

    private fun has(p: String) = ContextCompat.checkSelfPermission(activity, p) == PackageManager.PERMISSION_GRANTED

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(status())
            "location" -> {
                if (has(Manifest.permission.ACCESS_FINE_LOCATION)) result.success("granted")
                else ask(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), "location", result)
            }
            "background" -> {
                when {
                    Build.VERSION.SDK_INT < Build.VERSION_CODES.Q -> result.success("granted")
                    has(Manifest.permission.ACCESS_BACKGROUND_LOCATION) -> result.success("granted")
                    !has(Manifest.permission.ACCESS_FINE_LOCATION) && !has(Manifest.permission.ACCESS_COARSE_LOCATION) ->
                        result.success("need_location")
                    // Android 10 shows a dialog with "Allow all the time"; 11+ opens the app's location page by itself
                    else -> ask(arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION), "background", result)
                }
            }
            "notifications" -> {
                when {
                    NotificationManagerCompat.from(activity).areNotificationsEnabled() -> result.success("granted")
                    Build.VERSION.SDK_INT >= 33 && !asked(Manifest.permission.POST_NOTIFICATIONS) ->
                        ask(arrayOf(Manifest.permission.POST_NOTIFICATIONS), "notifications", result)
                    Build.VERSION.SDK_INT >= 33 && ActivityCompat.shouldShowRequestPermissionRationale(activity, Manifest.permission.POST_NOTIFICATIONS) ->
                        ask(arrayOf(Manifest.permission.POST_NOTIFICATIONS), "notifications", result)
                    else -> {
                        openNotificationSettings()
                        result.success("settings")
                    }
                }
            }
            "battery" -> {
                if (ignoringBattery()) {
                    result.success("granted")
                } else {
                    open(
                        Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:" + activity.packageName)),
                        Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
                    )
                    result.success("settings")
                }
            }
            "gps" -> gps(result)
            "fullScreen" -> {
                if (Build.VERSION.SDK_INT >= 34 && !canFullScreen()) {
                    open(
                        Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, Uri.parse("package:" + activity.packageName)),
                        appDetails(),
                    )
                    result.success("settings")
                } else {
                    result.success("granted")
                }
            }
            "appSettings" -> {
                open(appDetails(), null)
                result.success("settings")
            }
            else -> result.notImplemented()
        }
    }

    fun status(): Map<String, Any> {
        val fine = has(Manifest.permission.ACCESS_FINE_LOCATION)
        val coarse = has(Manifest.permission.ACCESS_COARSE_LOCATION)
        val background = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) fine || coarse
        else has(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        return mapOf(
            "sdk" to Build.VERSION.SDK_INT,
            "gps" to gpsOn(),
            "location" to (fine || coarse),
            "precise" to fine,
            "background" to background,
            "notifications" to NotificationManagerCompat.from(activity).areNotificationsEnabled(),
            "battery" to ignoringBattery(),
            "fullScreen" to canFullScreen(),
        )
    }

    // ---- results coming back to the activity ----

    fun onPermissionResult(requestCode: Int): Boolean {
        if (requestCode != REQ_PERM) return false
        val r = pending ?: return true
        pending = null
        val granted = when (pendingKind) {
            "location" -> has(Manifest.permission.ACCESS_FINE_LOCATION)
            "background" -> Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || has(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
            "notifications" -> NotificationManagerCompat.from(activity).areNotificationsEnabled()
            else -> pendingPerms.all { has(it) }
        }
        if (granted) {
            r.success("granted")
            return true
        }
        // Android didn't (or won't any more) show its dialog: open the settings page where it can be allowed
        val blocked = pendingPerms.none { ActivityCompat.shouldShowRequestPermissionRationale(activity, it) }
        if (blocked || pendingKind == "background") {
            if (pendingKind == "notifications") openNotificationSettings() else open(appDetails(), null)
            r.success("settings")
        } else {
            r.success("denied")
        }
        return true
    }

    fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != REQ_GPS) return false
        val r = pending ?: return true
        pending = null
        r.success(if (resultCode == Activity.RESULT_OK || gpsOn()) "granted" else "denied")
        return true
    }

    // ---- helpers ----

    private fun ask(perms: Array<String>, kind: String, result: MethodChannel.Result) {
        pending?.success("denied")
        pending = result
        pendingKind = kind
        pendingPerms = perms
        val prefs = activity.getSharedPreferences("ht_permissions", Context.MODE_PRIVATE).edit()
        perms.forEach { prefs.putBoolean(it, true) }
        prefs.apply()
        ActivityCompat.requestPermissions(activity, perms, REQ_PERM)
    }

    private fun asked(p: String) =
        activity.getSharedPreferences("ht_permissions", Context.MODE_PRIVATE).getBoolean(p, false)

    // Google's one-tap "Turn on location" dialog; the location settings page if the phone has no Play services
    private fun gps(result: MethodChannel.Result) {
        if (gpsOn()) {
            result.success("granted")
            return
        }
        try {
            val req = LocationSettingsRequest.Builder()
                .addLocationRequest(LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 10000L).build())
                .setAlwaysShow(true)
                .build()
            LocationServices.getSettingsClient(activity).checkLocationSettings(req)
                .addOnSuccessListener { result.success("granted") }
                .addOnFailureListener { e ->
                    if (e is ResolvableApiException) {
                        try {
                            pending?.success("denied")
                            pending = result
                            pendingKind = "gps"
                            e.startResolutionForResult(activity, REQ_GPS)
                        } catch (x: Exception) {
                            pending = null
                            open(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS), null)
                            result.success("settings")
                        }
                    } else {
                        open(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS), null)
                        result.success("settings")
                    }
                }
        } catch (e: Throwable) {
            open(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS), null)
            result.success("settings")
        }
    }

    private fun gpsOn(): Boolean {
        val lm = activity.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) lm.isLocationEnabled
        else lm.isProviderEnabled(LocationManager.GPS_PROVIDER) || lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
    }

    private fun ignoringBattery(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val pm = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
        return pm.isIgnoringBatteryOptimizations(activity.packageName)
    }

    private fun canFullScreen(): Boolean {
        if (Build.VERSION.SDK_INT < 34) return true
        val nm = activity.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return nm.canUseFullScreenIntent()
    }

    private fun appDetails() = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + activity.packageName))

    private fun openNotificationSettings() {
        val i = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
        } else {
            appDetails()
        }
        open(i, appDetails())
    }

    private fun open(intent: Intent, fallback: Intent?) {
        try {
            activity.startActivity(intent)
        } catch (e: Exception) {
            try {
                activity.startActivity(fallback ?: appDetails())
            } catch (x: Exception) {
            }
        }
    }
}
