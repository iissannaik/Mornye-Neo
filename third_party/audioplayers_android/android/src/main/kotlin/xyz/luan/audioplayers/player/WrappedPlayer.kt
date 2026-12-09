package xyz.luan.audioplayers.player

import android.content.Context
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import xyz.luan.audioplayers.AudioContextAndroid
import xyz.luan.audioplayers.AudioplayersPlugin
import xyz.luan.audioplayers.EventHandler
import xyz.luan.audioplayers.PlayerMode
import xyz.luan.audioplayers.PlayerMode.LOW_LATENCY
import xyz.luan.audioplayers.PlayerMode.MEDIA_PLAYER
import xyz.luan.audioplayers.ReleaseMode
import xyz.luan.audioplayers.source.Source
import kotlin.math.min
import kotlin.math.pow

// For some reason this cannot be accessed from MediaPlayer.MEDIA_ERROR_SYSTEM
private const val MEDIA_ERROR_SYSTEM = -2147483648

/** Steps of the gain ramp at a start, and the wait between them. */
private const val START_RAMP_STEPS = 80
private const val START_RAMP_STEP_MS = 10L

class WrappedPlayer internal constructor(
    private val ref: AudioplayersPlugin,
    val eventHandler: EventHandler,
    var context: AudioContextAndroid,
    private val soundPoolManager: SoundPoolManager,
) {
    private var player: PlayerWrapper? = null
    private val dispatch = ref.playbackDispatcher()

    fun onPlaybackThread(action: () -> Unit) = dispatch(action)

    /** The player MediaPlayer starts the moment this one completes. */
    private var next: WrappedPlayer? = null

    /**
     * Whether the platform may spatialize this player's audio (behavior auto)
     * or must not (never). MediaPlayer reads its attributes as a source loads,
     * so a change applies from the next source.
     */
    var spatialAudio = true

    /** Pitch shift in semitones, kept for every source of this player. */
    var pitchSemitones = 0.0
        private set

    /** Whether the pitch follows [rate] instead of staying put. */
    var pitchFollowsRate = false
        private set

    /**
     * Applies at once while playing, otherwise from the next start, like
     * [rate]: setting playback parameters starts a paused MediaPlayer.
     */
    fun setPitch(semitones: Double, followsRate: Boolean) {
        check(semitones.isFinite()) { "semitones must be finite" }
        check(Build.VERSION.SDK_INT >= Build.VERSION_CODES.M || (semitones == 0.0 && !followsRate)) {
            "Changing the pitch is only available for Android M/23+"
        }
        if (pitchSemitones == semitones && pitchFollowsRate == followsRate) return
        pitchSemitones = semitones
        pitchFollowsRate = followsRate
        if (playing && prepared && !released) player?.setRate(rate)
    }

    /**
     * The MediaPlayer pitch at [rate]: 2^(semitones/12), times [rate] when
     * the pitch follows it, within the platform's 0.25 to 4.
     */
    fun pitchAt(rate: Float): Float {
        val shift = 2.0.pow(pitchSemitones / 12) * if (pitchFollowsRate) rate else 1f
        return shift.toFloat().coerceIn(0.25f, 4f)
    }

    fun setEqualizer(configuration: Map<String, Any?>) {
        val output = player as? MediaPlayerWrapper
        if (output != null) output.setEqualizer(configuration)
    }

    /**
     * Chains [player], prepared and paused, to start as this source ends,
     * without a gap. Null unlinks it.
     */
    fun setNext(player: WrappedPlayer?) {
        val current = this.player as? MediaPlayerWrapper
        if (player == null) {
            next = null
            if (!released && current != null) current.setNext(null)
            return
        }
        check(!released && prepared && current != null) { "This player has no prepared source" }
        val following = player.player as? MediaPlayerWrapper
        check(!player.released && player.prepared && following != null) {
            "The next player has no prepared source"
        }
        current.setNext(following)
        next = player
    }

    /** MediaPlayer started this player as the previous one completed. */
    private fun continueAfterPrevious() {
        if (released || !prepared || playing) return
        playing = true
        // The previous song's tail runs into this one: no ramp.
        requestFocusAndStart(fadeIn = false)
    }

    var source: Source? = null
        set(value) {
            if (field != value) {
                cancelRamp()
                handleLog("source set (prepared=$prepared)")
                // Resetting MediaPlayer drops its link to the next player.
                next = null
                if (value != null) {
                    val player = getOrCreatePlayer()
                    player.setSource(value)
                    player.configAndPrepare()
                } else {
                    released = true
                    prepared = false
                    playing = false
                    player?.release()
                }
                field = value
            } else {
                ref.handlePrepared(this, true)
            }
        }

    var volume = 1.0f
        set(value) {
            val changed = field != value
            field = value
            cancelRamp()
            if (!released) {
                player?.setVolumeAndBalance(value, balance)
                if (changed) handleLog("volume $value")
            }
        }

    var balance = 0.0f
        set(value) {
            if (field != value) {
                field = value
                cancelRamp()
                if (!released) {
                    player?.setVolumeAndBalance(volume, value)
                }
            }
        }

    var rate = 1.0f
        set(value) {
            if (field != value) {
                field = value
                if (playing) {
                    player?.setRate(value)
                }
            }
        }

    var releaseMode = ReleaseMode.RELEASE
        set(value) {
            if (field != value) {
                field = value
                if (!released) {
                    player?.setLooping(isLooping)
                }
            }
        }

    val isLooping: Boolean
        get() = releaseMode == ReleaseMode.LOOP

    var playerMode: PlayerMode = MEDIA_PLAYER
        set(value) {
            if (field != value) {
                field = value

                // if the player exists, we need to re-create it from scratch;
                // this will probably cause music to pause for a second
                player?.let {
                    shouldSeekTo = maybeGetCurrentPosition()
                    prepared = false
                    it.release()
                }
                initPlayer()
            }
        }

    var released = true

    var prepared: Boolean = false
        set(value) {
            if (field != value) {
                field = value
                ref.handlePrepared(this, value)
            }
        }

    var playing = false
    var shouldSeekTo = -1

    /** Whether the next start ramps in; gapless continuation does not. */
    private var fadeInOnStart = true

    /** The running start ramp; a new one, a pause or a source change ends it. */
    private var rampToken = 0

    private val focusManager = FocusManager.create(
        this,
        onGranted = {
            // Check if in playing state, as the focus can also be gained e.g. after a phone call, even if not playing.
            if (playing) {
                handleLog("start (fade=$fadeInOnStart)")
                startPlayer(fadeIn = fadeInOnStart)
            }
        },
        onLoss = { isTransient ->
            if (isTransient) {
                // Do not check or set playing state, as the state should be recovered after granting focus again.
                player?.pause()
            } else {
                // Audio focus won't be recovered
                pause()
            }
        },
    )

    private fun maybeGetCurrentPosition(): Int {
        // for Sound Pool, we can't get current position, so we just start over
        return runCatching { player?.getCurrentPosition().takeUnless { it == 0 } }.getOrNull() ?: -1
    }

    private fun getOrCreatePlayer(): PlayerWrapper {
        val currentPlayer = player
        return if (released || currentPlayer == null) {
            createPlayer().also {
                player = it
                released = false
            }
        } else if (prepared) {
            currentPlayer.also {
                it.reset()
                prepared = false
            }
        } else {
            currentPlayer
        }
    }

    fun updateAudioContext(audioContext: AudioContextAndroid) {
        if (context == audioContext) {
            return
        }
        if (context.audioFocus != AudioManager.AUDIOFOCUS_NONE &&
            audioContext.audioFocus == AudioManager.AUDIOFOCUS_NONE
        ) {
            focusManager.handleStop()
        }
        // Changing player-only settings must not reset the system's audio route.
        if (context.audioMode != audioContext.audioMode) {
            audioManager.mode = audioContext.audioMode
        }
        if (context.isSpeakerphoneOn != audioContext.isSpeakerphoneOn) {
            audioManager.isSpeakerphoneOn = audioContext.isSpeakerphoneOn
        }
        this.context = audioContext.copy()

        player?.let { p ->
            p.stop()
            prepared = false
            // Context is only applied, once the player.reset() was called
            p.updateContext(context)
            source?.let {
                p.setSource(it)
                p.configAndPrepare()
            }
        }
    }

    // Getters

    /**
     * Returns the duration of the media in milliseconds, if available.
     */
    fun getDuration(): Int? {
        return if (prepared) player?.getDuration() else null
    }

    /**
     * Returns the current position of the playback in milliseconds, if available.
     */
    fun getCurrentPosition(): Int? {
        return if (prepared) player?.getCurrentPosition() else null
    }

    val applicationContext: Context
        get() = ref.getApplicationContext()

    val audioManager: AudioManager
        get() = ref.getAudioManager()

    /**
     * Playback handling methods
     */
    fun play() {
        if (!playing && !released) {
            handleLog("play (prepared=$prepared)")
            playing = true
            if (player == null) {
                initPlayer()
            } else if (prepared) {
                requestFocusAndStart(fadeIn = true)
            }
        }
    }

    // Try to get audio focus and then start.
    private fun requestFocusAndStart(fadeIn: Boolean) {
        fadeInOnStart = fadeIn
        focusManager.maybeRequestAudioFocus()
    }

    /**
     * Starts [player], ramping the gain in from silence when [fadeIn]: a
     * start at a waveform edge clicks as a pause does. The ramp runs on the
     * playback thread in steps; a newer request ([rampToken]) wins over it.
     */
    private fun startPlayer(fadeIn: Boolean) {
        val output = player ?: return
        val target = volume
        rampToken++
        if (!fadeIn) {
            output.setVolumeAndBalance(target, balance)
            output.start()
            return
        }
        output.setVolumeAndBalance(0f, balance)
        output.start()
        rampIn(rampToken, target)
    }

    /** The steps of [startPlayer]'s ramp; a long one is still inaudible. */
    private fun rampIn(token: Int, target: Float) {
        var step = 0
        fun next() {
            if (token != rampToken || released) return
            step++
            player?.setVolumeAndBalance(target * step / START_RAMP_STEPS, balance)
            if (step < START_RAMP_STEPS) {
                ref.playbackPostDelayed(START_RAMP_STEP_MS) { next() }
            }
        }
        next()
    }

    /** Drops a running ramp; the caller sets the volume it wants next. */
    private fun cancelRamp() {
        rampToken++
    }

    /**
     * MediaPlayer pauses wherever the waveform is, which clicks. A gain ramp
     * of a few milliseconds is inaudible and, run here, cannot be overtaken
     * by the next source: the platform thread stays busy until it is done.
     * Leaves the gain at silence; [stop] puts it back once paused.
     */
    private fun fadeOutBeforeStop(): Boolean {
        if (!playing || !prepared) return false
        val target = volume
        for (step in 1..5) {
            player?.setVolumeAndBalance(target * (1 - step / 5f), balance)
            Thread.sleep(5)
        }
        return true
    }

    fun stop() {
        focusManager.handleStop()
        if (released) {
            return
        }
        cancelRamp()
        handleLog("stop (playing=$playing prepared=$prepared)")
        if (releaseMode != ReleaseMode.RELEASE) {
            val faded = fadeOutBeforeStop()
            pause()
            if (prepared) {
                if (player?.isLiveStream() == true) {
                    player?.stop()
                    prepared = false
                    player?.prepare()
                } else {
                    // MediaPlayer does not allow to call player.seekTo after calling player.stop
                    seek(0)
                }
            }
            if (faded) player?.setVolumeAndBalance(volume, balance)
        } else {
            release()
        }
    }

    fun release() {
        focusManager.handleStop()
        cancelRamp()
        if (released) {
            return
        }
        if (playing) {
            player?.stop()
        }

        // Setting source to null will reset released, prepared and playing
        // and also calls player.release()
        source = null
        player = null
    }

    fun pause() {
        if (playing) {
            handleLog("pause")
            playing = false
            if (prepared) {
                cancelRamp()
                player?.pause()
            }
        }
    }

    // seek operations cannot be called until after
    // the player is ready.
    fun seek(position: Int) {
        handleLog("seek $position ms (prepared=$prepared)")
        shouldSeekTo = if (prepared && player?.isLiveStream() != true) {
            player?.seekTo(position)
            -1
        } else {
            position
        }
    }

    /**
     * Player callbacks
     */
    fun onPrepared() {
        handleLog("prepared")
        prepared = true
        ref.handleDuration(this)
        if (playing) {
            requestFocusAndStart(fadeIn = true)
        }
        if (shouldSeekTo >= 0 && player?.isLiveStream() != true) {
            player?.seekTo(shouldSeekTo)
        }
    }

    fun onCompletion() {
        val following = next
        next = null
        following?.continueAfterPrevious()
        if (releaseMode != ReleaseMode.LOOP) {
            stop()
        }
        ref.handleComplete(this)
    }

    @Suppress("UNUSED_PARAMETER")
    fun onBuffering(percent: Int) {
        // TODO(luan): expose this as a stream
    }

    fun onSeekComplete() {
        handleLog("seek complete")
        ref.handleSeekComplete(this)
    }

    fun handleLog(message: String) {
        ref.handleLog(this, message)
    }

    fun handleError(errorCode: String?, errorMessage: String?, errorDetails: Any?) {
        ref.handleError(this, errorCode, errorMessage, errorDetails)
    }

    fun onError(what: Int, extra: Int): Boolean {
        val wasPrepared = prepared
        prepared = false
        playing = false
        focusManager.handleStop()
        val whatMsg = if (what == MediaPlayer.MEDIA_ERROR_SERVER_DIED) {
            "MEDIA_ERROR_SERVER_DIED"
        } else {
            "MEDIA_ERROR_UNKNOWN {what:$what}"
        }
        val extraMsg = when (extra) {
            MEDIA_ERROR_SYSTEM -> "MEDIA_ERROR_SYSTEM"
            MediaPlayer.MEDIA_ERROR_IO -> "MEDIA_ERROR_IO"
            MediaPlayer.MEDIA_ERROR_MALFORMED -> "MEDIA_ERROR_MALFORMED"
            MediaPlayer.MEDIA_ERROR_UNSUPPORTED -> "MEDIA_ERROR_UNSUPPORTED"
            MediaPlayer.MEDIA_ERROR_TIMED_OUT -> "MEDIA_ERROR_TIMED_OUT"
            else -> "MEDIA_ERROR_UNKNOWN {extra:$extra}"
        }
        handleError(
            "AndroidAudioError",
            if (wasPrepared) {
                "Android could not play this audio."
            } else {
                "Android could not open this audio source."
            },
            "$whatMsg, $extraMsg",
        )
        // An unhandled error also invokes OnCompletionListener, which would
        // incorrectly advance the application's queue after a playback failure.
        return true
    }

    /**
     * Internal logic. Private methods
     */

    /**
     * Create new player
     */
    private fun createPlayer(): PlayerWrapper {
        return when (playerMode) {
            MEDIA_PLAYER -> MediaPlayerWrapper(this)
            LOW_LATENCY -> SoundPoolPlayer(this, soundPoolManager)
        }
    }

    /**
     * Create new player, assign and configure source
     */
    private fun initPlayer() {
        val player = createPlayer()
        // Need to set player before calling prepare, as onPrepared may is called before player is assigned
        this.player = player
        source?.let {
            player.setSource(it)
            player.configAndPrepare()
        }
    }

    private fun PlayerWrapper.configAndPrepare() {
        setVolumeAndBalance(volume, balance)
        setLooping(isLooping)
        prepare()
    }

    private fun PlayerWrapper.setVolumeAndBalance(volume: Float, balance: Float) {
        val leftVolume = min(1f, 1f - balance) * volume
        val rightVolume = min(1f, 1f + balance) * volume
        setVolume(leftVolume, rightVolume)
    }

    fun dispose() {
        release()
        eventHandler.dispose()
    }
}
