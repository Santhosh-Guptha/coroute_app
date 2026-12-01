package space.devmonks.coroute_app

import android.bluetooth.BluetoothManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorManager
import android.net.Uri
import android.os.Build
import android.provider.Settings

/**
 * Single source of truth for Android OEM/brand/model normalization, hardware capability
 * inspection, and manufacturer-specific safe fallbacks.
 *
 * Addresses inconsistencies where sub-brands expose different values across [Build.MANUFACTURER]
 * and [Build.BRAND] (for example POCO/Redmi under Xiaomi, iQOO under vivo, realme under OPPO,
 * or Transsion brands Tecno/Infinix/itel).
 */
object DeviceCompat {

    private data class OemAlias(val canonical: String, val tokens: List<String>)

    private val oemAliases = listOf(
        OemAlias("xiaomi", listOf("xiaomi", "redmi", "poco", "blackshark")),
        OemAlias("samsung", listOf("samsung")),
        OemAlias("oneplus", listOf("oneplus")),
        OemAlias("oppo", listOf("oppo", "realme")),
        OemAlias("vivo", listOf("vivo", "iqoo")),
        OemAlias("huawei", listOf("huawei", "honor")),
        OemAlias("motorola", listOf("motorola", "moto", "lenovo")),
        OemAlias("transsion", listOf("tecno", "infinix", "itel")),
        OemAlias("google", listOf("google")),
    )

    fun canonicalOem(
        manufacturer: String = Build.MANUFACTURER ?: "",
        brand: String = Build.BRAND ?: "",
    ): String {
        val m = manufacturer.trim().lowercase()
        val b = brand.trim().lowercase()
        for (alias in oemAliases) {
            if (alias.tokens.any { tok -> m.contains(tok) || b.contains(tok) }) {
                return alias.canonical
            }
        }
        return when {
            m.isNotEmpty() -> m
            b.isNotEmpty() -> b
            else -> "other"
        }
    }

    /**
     * Samsung's stock Messages app expects comma-separated recipients in `smsto:` URIs while most
     * other Android OEMs expect semicolons. Checks both [Build.MANUFACTURER] and [Build.BRAND].
     */
    fun smsRecipientSeparator(
        manufacturer: String = Build.MANUFACTURER ?: "",
        brand: String = Build.BRAND ?: "",
    ): String = if (canonicalOem(manufacturer, brand) == "samsung") "," else ";"

    /**
     * Collects normalized identity and sensor/radio hardware capabilities without device identifiers.
     */
    fun deviceInfoMap(context: Context): Map<String, Any> {
        val pm = context.packageManager
        val sensors = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        val accelWake = sensors?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER, true)
        val accelStd = sensors?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        val accel = accelWake ?: accelStd
        val gyroWake = sensors?.getDefaultSensor(Sensor.TYPE_GYROSCOPE, true)
        val gyroStd = sensors?.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
        val gyro = gyroWake ?: gyroStd

        val btManager = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = btManager?.adapter
        var bleCodedPhy = false
        var bleExtendedAdv = false
        if (adapter != null && Build.VERSION.SDK_INT >= 26) {
            try {
                bleCodedPhy = adapter.isLeCodedPhySupported
                bleExtendedAdv = adapter.isLeExtendedAdvertisingSupported
            } catch (_: Throwable) {
            }
        }

        val manufacturer = Build.MANUFACTURER ?: ""
        val brand = Build.BRAND ?: ""
        return mapOf(
            "manufacturer" to manufacturer,
            "brand" to brand,
            "model" to (Build.MODEL ?: ""),
            "device" to (Build.DEVICE ?: ""),
            "hardware" to (Build.HARDWARE ?: ""),
            "board" to (Build.BOARD ?: ""),
            "canonicalOem" to canonicalOem(manufacturer, brand),
            "sdkInt" to Build.VERSION.SDK_INT,
            "release" to (Build.VERSION.RELEASE ?: ""),
            "cpuAbi" to (Build.SUPPORTED_ABIS?.firstOrNull() ?: System.getProperty("os.arch") ?: ""),
            "hasAccel" to (accel != null),
            "accelFifo" to (accel?.fifoMaxEventCount ?: 0),
            "accelMinDelayUs" to (accel?.minDelay ?: 0),
            "accelWakeUp" to (accelWake != null),
            "hasGyro" to (gyro != null),
            "gyroFifo" to (gyro?.fifoMaxEventCount ?: 0),
            "gyroMinDelayUs" to (gyro?.minDelay ?: 0),
            "hasLocation" to (pm.hasSystemFeature(PackageManager.FEATURE_LOCATION_GPS) ||
                pm.hasSystemFeature(PackageManager.FEATURE_LOCATION)),
            "hasTelephony" to pm.hasSystemFeature(PackageManager.FEATURE_TELEPHONY),
            "hasBle" to (adapter != null && pm.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)),
            "bleCodedPhy" to bleCodedPhy,
            "bleExtendedAdv" to bleExtendedAdv,
        )
    }

    /**
     * Opens the OEM-specific background/autostart battery management page using normalized
     * manufacturer + brand detection, falling back cleanly to the app's own details settings.
     */
    fun openOemBatterySettings(context: Context): Boolean {
        val pkg = context.packageName
        val candidates = ArrayList<Intent>()
        fun comp(packageName: String, className: String): Intent =
            Intent().setComponent(ComponentName(packageName, className)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

        when (canonicalOem()) {
            "xiaomi" -> {
                candidates.add(comp("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"))
                candidates.add(
                    comp("com.miui.powerkeeper", "com.miui.powerkeeper.ui.HiddenAppsConfigActivity")
                        .putExtra("package_name", pkg)
                        .putExtra("package_label", "CoRoute")
                )
                candidates.add(comp("com.miui.securitycenter", "com.miui.powercenter.PowerSettings"))
            }
            "samsung" -> {
                candidates.add(comp("com.samsung.android.lool", "com.samsung.android.sm.battery.ui.BatteryActivity"))
                candidates.add(comp("com.samsung.android.lool", "com.samsung.android.sm.ui.battery.BatteryActivity"))
                candidates.add(comp("com.samsung.android.sm", "com.samsung.android.sm.battery.ui.BatteryActivity"))
                candidates.add(comp("com.samsung.android.sm", "com.samsung.android.sm.ui.battery.BatteryActivity"))
            }
            "oneplus" -> {
                candidates.add(comp("com.oneplus.security", "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity"))
                candidates.add(comp("com.oplus.battery", "com.oplus.powermanager.fuelgaue.PowerControlActivity"))
            }
            "oppo" -> {
                candidates.add(comp("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"))
                candidates.add(comp("com.coloros.safecenter", "com.coloros.safecenter.startupapp.StartupAppListActivity"))
                candidates.add(comp("com.oplus.battery", "com.oplus.powermanager.fuelgaue.PowerControlActivity"))
                candidates.add(comp("com.oppo.safe", "com.oppo.safe.permission.startup.StartupAppListActivity"))
                candidates.add(comp("com.coloros.oppoguardelf", "com.coloros.powermanager.fuelgaue.PowerUsageModelActivity"))
            }
            "vivo" -> {
                candidates.add(comp("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"))
                candidates.add(comp("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.BgStartUpManagerActivity"))
                candidates.add(comp("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager"))
                candidates.add(comp("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity"))
            }
            "huawei" -> {
                candidates.add(comp("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"))
                candidates.add(comp("com.huawei.systemmanager", "com.huawei.systemmanager.optimize.process.ProtectActivity"))
                candidates.add(comp("com.huawei.systemmanager", "com.huawei.systemmanager.appcontrol.activity.StartupAppControlActivity"))
            }
            "transsion" -> {
                candidates.add(comp("com.transsion.phonemaster", "com.cyin.himgr.autostart.AutoStartActivity"))
                candidates.add(comp("com.transsion.batterymaster", "com.transsion.batterymaster.MainActivity"))
            }
        }

        for (intent in candidates) {
            if (tryStart(context, intent)) return true
        }

        val appDetails = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", pkg, null))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (tryStart(context, appDetails)) return true

        val batteryFallback = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return tryStart(context, batteryFallback)
    }

    private fun tryStart(context: Context, intent: Intent): Boolean {
        return try {
            if (intent.resolveActivity(context.packageManager) == null) return false
            context.startActivity(intent)
            true
        } catch (_: Throwable) {
            false
        }
    }
}
