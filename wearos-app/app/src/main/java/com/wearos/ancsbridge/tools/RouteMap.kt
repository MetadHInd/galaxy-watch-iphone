package com.wearos.ancsbridge.tools

/** The map of one route as the iPhone drew it, only in memory and only until the trip ends. Pure. */
internal class RouteMap(private val most: Int = 8_000_000) {
    private companion object {
        /** Squares kept ahead: 45 km in a car. Even the heaviest ones fit in [most]. */
        const val AHEAD = 300
        /** From here on, the squares are not on the route and have no next one. */
        const val LAST = 1_000
        const val CLOSE = 3
        const val SOON_MS = 4_000L
        const val LATER_MS = 30_000L
    }

    private val squares = LinkedHashMap<Long, ByteArray>()
    private var size = 0
    private var absent = 0L
    private var absentAt = 0L

    operator fun get(key: Long): ByteArray? = squares[key]

    /** Keeps a square and answers which ones, the oldest, made room for it. */
    fun keep(key: Long, image: ByteArray): List<Long> {
        remove(key)
        squares[key] = image
        size += image.size
        val gone = ArrayList<Long>()
        while (size > most && squares.size > 1) gone += squares.keys.first().also(::remove)
        return gone
    }

    fun remove(key: Long) { squares.remove(key)?.let { size -= it.size } }

    /** The iPhone has not drawn it yet, or the route ends before. */
    fun absent(key: Long, now: Long) { absent = key; absentAt = now }

    /** The first square still to come, from the one shown here to the end of the route. Null when there is nothing to ask for now. */
    fun missing(here: Long, now: Long): Long? {
        val index = (here and 0x3FF).toInt()
        val last = if (index > LAST) here else here + minOf(AHEAD, LAST - index)
        val next = (here..last).firstOrNull { it !in squares } ?: return null
        val wait = if (next - here <= CLOSE) SOON_MS else LATER_MS
        return next.takeIf { it != absent || now - absentAt >= wait }
    }

    fun clear() {
        squares.clear()
        size = 0
        absent = 0
    }
}
