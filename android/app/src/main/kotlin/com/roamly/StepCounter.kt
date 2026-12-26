package com.roamly

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager

/**
 * Keeps the hardware step counter registered while a hike is recorded. Lives in the application (not the activity),
 * so it keeps counting while the recording runs as a foreground service with the activity gone.
 */
object StepCounter : SensorEventListener {
    @Volatile private var latest: Long = -1
    private var manager: SensorManager? = null

    fun available(ctx: Context): Boolean =
        (ctx.getSystemService(Context.SENSOR_SERVICE) as SensorManager).getDefaultSensor(Sensor.TYPE_STEP_COUNTER) != null

    fun start(ctx: Context): Boolean {
        if (manager != null) return true
        val sm = ctx.applicationContext.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val sensor = sm.getDefaultSensor(Sensor.TYPE_STEP_COUNTER) ?: return false
        // batching up to 10 s is fine: the counter is cumulative, nothing gets lost
        val ok = sm.registerListener(this, sensor, SensorManager.SENSOR_DELAY_NORMAL, 10_000_000)
        if (ok) manager = sm
        return ok
    }

    fun stop() {
        manager?.unregisterListener(this)
        manager = null
    }

    /** Steps since boot as last reported, or -1 before the first report. */
    fun read(): Long = latest

    override fun onSensorChanged(event: SensorEvent) {
        latest = event.values[0].toLong()
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
}
