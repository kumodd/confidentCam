package com.confidentcam.confident_cam

import android.app.Activity
import android.content.Intent
import android.content.IntentSender
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.android.play.core.appupdate.AppUpdateInfo
import com.google.android.play.core.appupdate.AppUpdateManager
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.appupdate.AppUpdateOptions
import com.google.android.play.core.install.InstallException
import com.google.android.play.core.install.InstallStateUpdatedListener
import com.google.android.play.core.install.model.ActivityResult
import com.google.android.play.core.install.model.AppUpdateType
import com.google.android.play.core.install.model.InstallStatus
import com.google.android.play.core.install.model.UpdateAvailability
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native Android bridge for the Google Play In-App Updates API (Flexible mode).
 *
 * Exposes:
 * - MethodChannel `com.confidentcam.confident_cam/in_app_update`:
 *     * `checkForUpdate` -> queries Play Core AppUpdateManager without hardcoded versions.
 *     * `startFlexibleUpdate` -> launches Google Play's native Flexible update sheet
 *       (Update / Later) and streams background download state.
 *     * `completeFlexibleUpdate` -> restarts the app to install a downloaded update.
 * - EventChannel `com.confidentcam.confident_cam/in_app_update/events`:
 *     * Streams InstallState transitions (pending, downloading, downloaded, installing,
 *       installed, failed, canceled) with byte progress and error codes.
 */
class PlayInAppUpdateManager(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val TAG = "PlayInAppUpdateManager"
        private const val METHOD_CHANNEL = "com.confidentcam.confident_cam/in_app_update"
        private const val EVENT_CHANNEL = "com.confidentcam.confident_cam/in_app_update/events"
        private const val REQUEST_CODE_FLEXIBLE_UPDATE = 9412
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val appUpdateManager: AppUpdateManager = AppUpdateManagerFactory.create(activity)
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)

    private var eventSink: EventChannel.EventSink? = null
    private var cachedUpdateInfo: AppUpdateInfo? = null
    private var pendingStartResult: MethodChannel.Result? = null
    private var listenerRegistered = false

    private val installStateListener = InstallStateUpdatedListener { state ->
        val statusName = mapInstallStatus(state.installStatus())
        val payload = mapOf(
            "status" to statusName,
            "bytesDownloaded" to state.bytesDownloaded(),
            "totalBytesToDownload" to state.totalBytesToDownload(),
            "errorCode" to state.installErrorCode(),
        )
        mainHandler.post {
            eventSink?.success(payload)
        }

        when (state.installStatus()) {
            InstallStatus.INSTALLED,
            InstallStatus.FAILED,
            InstallStatus.CANCELED -> unregisterInstallListener()
            else -> Unit
        }
    }

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkForUpdate" -> handleCheckForUpdate(result)
            "startFlexibleUpdate" -> handleStartFlexibleUpdate(result)
            "completeFlexibleUpdate" -> handleCompleteFlexibleUpdate(result)
            else -> result.notImplemented()
        }
    }

    private fun handleCheckForUpdate(result: MethodChannel.Result) {
        try {
            appUpdateManager.appUpdateInfo
                .addOnSuccessListener { info ->
                    cachedUpdateInfo = info
                    val availability = info.updateAvailability()
                    val updateAvailable =
                        availability == UpdateAvailability.UPDATE_AVAILABLE ||
                            availability == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS
                    val flexibleAllowed =
                        info.isUpdateTypeAllowed(AppUpdateType.FLEXIBLE)
                    val immediateAllowed =
                        info.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE)
                    val installStatus = mapInstallStatus(info.installStatus())

                    // If a background download is already running, attach listener so
                    // Flutter is notified the moment it finishes downloading.
                    if (info.installStatus() == InstallStatus.DOWNLOADING ||
                        info.installStatus() == InstallStatus.PENDING
                    ) {
                        registerInstallListener()
                    }

                    result.success(
                        mapOf(
                            "supported" to true,
                            "updateAvailable" to updateAvailable,
                            "flexibleAllowed" to flexibleAllowed,
                            "immediateAllowed" to immediateAllowed,
                            "installStatus" to installStatus,
                            "availableVersionCode" to info.availableVersionCode(),
                            "updatePriority" to info.updatePriority(),
                            "stalenessDays" to info.clientVersionStalenessDays(),
                        ),
                    )
                }
                .addOnFailureListener { error ->
                    val errorCode = (error as? InstallException)?.errorCode
                    Log.i(
                        TAG,
                        "Play in-app update check unavailable (code=$errorCode): ${error.message}",
                    )
                    result.success(
                        mapOf(
                            "supported" to false,
                            "updateAvailable" to false,
                            "flexibleAllowed" to false,
                            "immediateAllowed" to false,
                            "installStatus" to "unknown",
                            "errorCode" to errorCode,
                            "errorMessage" to (error.message ?: "Update check unavailable"),
                        ),
                    )
                }
        } catch (t: Throwable) {
            Log.w(TAG, "Unexpected error checking for update", t)
            result.success(
                mapOf(
                    "supported" to false,
                    "updateAvailable" to false,
                    "flexibleAllowed" to false,
                    "immediateAllowed" to false,
                    "installStatus" to "unknown",
                    "errorMessage" to (t.message ?: "Unexpected update check error"),
                ),
            )
        }
    }

    private fun handleStartFlexibleUpdate(result: MethodChannel.Result) {
        if (pendingStartResult != null) {
            result.success("in_progress")
            return
        }

        val info = cachedUpdateInfo
        if (info != null) {
            launchFlexibleFlow(info, result)
            return
        }

        appUpdateManager.appUpdateInfo
            .addOnSuccessListener { freshInfo ->
                cachedUpdateInfo = freshInfo
                launchFlexibleFlow(freshInfo, result)
            }
            .addOnFailureListener { error ->
                Log.w(TAG, "Failed to fetch AppUpdateInfo before starting flexible flow", error)
                result.success("failed")
            }
    }

    private fun launchFlexibleFlow(info: AppUpdateInfo, result: MethodChannel.Result) {
        val availability = info.updateAvailability()
        val canStart =
            (availability == UpdateAvailability.UPDATE_AVAILABLE ||
                availability == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS) &&
                info.isUpdateTypeAllowed(AppUpdateType.FLEXIBLE)

        if (!canStart) {
            result.success("not_available")
            return
        }

        try {
            registerInstallListener()
            pendingStartResult = result
            val options = AppUpdateOptions.newBuilder(AppUpdateType.FLEXIBLE).build()
            @Suppress("DEPRECATION")
            val started = appUpdateManager.startUpdateFlowForResult(
                info,
                activity,
                options,
                REQUEST_CODE_FLEXIBLE_UPDATE,
            )
            if (!started) {
                pendingStartResult = null
                unregisterInstallListener()
                result.success("not_started")
            }
        } catch (e: IntentSender.SendIntentException) {
            Log.w(TAG, "Failed to send flexible update intent", e)
            pendingStartResult = null
            unregisterInstallListener()
            result.success("failed")
        } catch (t: Throwable) {
            Log.w(TAG, "Unexpected error starting flexible update flow", t)
            pendingStartResult = null
            unregisterInstallListener()
            result.success("failed")
        }
    }

    private fun handleCompleteFlexibleUpdate(result: MethodChannel.Result) {
        try {
            appUpdateManager.completeUpdate()
                .addOnSuccessListener {
                    unregisterInstallListener()
                    result.success(true)
                }
                .addOnFailureListener { error ->
                    Log.w(TAG, "Failed to complete flexible update", error)
                    result.success(false)
                }
        } catch (t: Throwable) {
            Log.w(TAG, "Unexpected error completing flexible update", t)
            result.success(false)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, @Suppress("UNUSED_PARAMETER") data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE_FLEXIBLE_UPDATE) {
            return false
        }

        val callback = pendingStartResult
        pendingStartResult = null

        val outcome = when (resultCode) {
            Activity.RESULT_OK -> "accepted"
            Activity.RESULT_CANCELED -> {
                unregisterInstallListener()
                "canceled"
            }
            ActivityResult.RESULT_IN_APP_UPDATE_FAILED -> {
                unregisterInstallListener()
                "failed"
            }
            else -> {
                unregisterInstallListener()
                "failed"
            }
        }

        callback?.success(outcome)
        return true
    }

    private fun registerInstallListener() {
        if (!listenerRegistered) {
            appUpdateManager.registerListener(installStateListener)
            listenerRegistered = true
        }
    }

    private fun unregisterInstallListener() {
        if (listenerRegistered) {
            try {
                appUpdateManager.unregisterListener(installStateListener)
            } catch (_: Throwable) {
            }
            listenerRegistered = false
        }
    }

    private fun mapInstallStatus(status: Int): String = when (status) {
        InstallStatus.PENDING -> "pending"
        InstallStatus.DOWNLOADING -> "downloading"
        InstallStatus.DOWNLOADED -> "downloaded"
        InstallStatus.INSTALLING -> "installing"
        InstallStatus.INSTALLED -> "installed"
        InstallStatus.FAILED -> "failed"
        InstallStatus.CANCELED -> "canceled"
        else -> "unknown"
    }

    fun dispose() {
        unregisterInstallListener()
        pendingStartResult = null
        cachedUpdateInfo = null
        eventSink = null
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
    }
}
