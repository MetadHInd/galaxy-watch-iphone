package com.wearos.ancsbridge.calls

/** The watch's own phone system. It sees the iPhone's calls while the hands-free link is up. */
interface WatchPhone {
    fun hasCall(): Boolean
    fun answer(): Boolean
    fun end(): Boolean
    fun dial(number: String): Boolean
}

/**
 * How a call is answered decides where its audio goes. Answered through the watch's phone system it
 * is a hands-free answer, so iOS sends the audio to the watch's speaker and microphone. Answered
 * through ANCS it is answered on the iPhone and the audio stays there.
 */
class CallAnswering(private val phone: WatchPhone) {

    enum class Route { WATCH, IPHONE }

    fun answer(): Route = if (phone.hasCall() && phone.answer()) Route.WATCH else Route.IPHONE

    fun decline(): Route = if (phone.hasCall() && phone.end()) Route.WATCH else Route.IPHONE
}
