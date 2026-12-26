package com.wearos.ancsbridge.health

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** What the watch shows about today. Display only and in memory: records follow their own path. */
data class TodayStats(val day: Long = 0, val steps: Long? = null, val distanceM: Double? = null, val bpm: Int? = null, val bpmAt: Long = 0,
                      val sleepMinutes: Long? = null) {

    /** Daily totals from another day are dropped, never carried over. */
    fun on(newDay: Long): TodayStats = if (newDay == day) this else TodayStats(newDay, bpm = bpm, bpmAt = bpmAt)

    fun withSteps(newDay: Long, total: Long): TodayStats =
        if (newDay < day) this else on(newDay).let { it.copy(steps = maxOf(total, it.steps ?: 0)) }

    fun withDistance(newDay: Long, metres: Double): TodayStats =
        if (newDay < day) this else on(newDay).let { it.copy(distanceM = maxOf(metres, it.distanceM ?: 0.0)) }

    /** Spans add up: a night with an interruption arrives in parts. */
    fun withSleep(newDay: Long, minutes: Long): TodayStats =
        if (newDay < day) this else on(newDay).let { it.copy(sleepMinutes = (it.sleepMinutes ?: 0) + minutes) }

    fun withHeartRate(value: Int, at: Long): TodayStats = if (at < bpmAt) this else copy(bpm = value, bpmAt = at)

    companion object {
        private val _state = MutableStateFlow(TodayStats())
        val state: StateFlow<TodayStats> = _state.asStateFlow()
        internal fun update(change: (TodayStats) -> TodayStats) { _state.value = change(_state.value) }
    }
}
