package org.tundraclans.game

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.SoundPool
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.runtime.*
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.core.content.ContextCompat

class GameActivity : ComponentActivity() {
    private val table by
        viewModels<TableModel> {
            androidx.lifecycle.ViewModelProvider.AndroidViewModelFactory(application)
        }
    private val archive =
        registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
            when (result.resultCode) {
                RESULT_OK -> result.data?.getStringExtra("archived-record")?.let(table::imported)
                LegacyActivity.RETURNED -> Unit
                else -> table.archiveFailed()
            }
        }
    private var activateAfterGrant = false
    private val microphone =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
            if (allowed) {
                if (
                    activateAfterGrant &&
                        lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)
                )
                    table.voice.microphone(true)
            } else {
                table.voice.permissionDenied()
                table.warn("microphone")
            }
            activateAfterGrant = false
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) reviewInvite(intent)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.rgb(17, 38, 35)),
        )
        setContent {
            CampTheme(table.prefs.language) {
                Feedback(table)
                NativeApp(
                    table,
                    openArchive = {
                        table.dismissArchiveFailure()
                        try {
                            archive.launch(ArchiveVisit.intent(this))
                        } catch (_: RuntimeException) {
                            table.archiveFailed()
                        }
                    },
                    askMic = { activate ->
                        if (
                            ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.RECORD_AUDIO,
                            ) == PackageManager.PERMISSION_GRANTED
                        ) {
                            if (activate) table.voice.microphone(true)
                        } else {
                            activateAfterGrant = activate
                            microphone.launch(Manifest.permission.RECORD_AUDIO)
                        }
                    },
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        reviewInvite(intent)
    }

    private fun reviewInvite(intent: Intent) {
        if (intent.action == Intent.ACTION_VIEW) intent.dataString?.let(table::reviewInvite)
    }

    @Composable
    private fun Feedback(table: TableModel) {
        val haptic = LocalHapticFeedback.current
        val pool =
            remember(table.prefs.sound) {
                if (table.prefs.sound)
                    SoundPool.Builder()
                        .setMaxStreams(1)
                        .setAudioAttributes(
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_GAME)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                                .build()
                        )
                        .build()
                else null
            }
        val tap = remember(pool) { pool?.load(this, R.raw.wood_tap, 1) }
        DisposableEffect(pool) { onDispose { pool?.release() } }
        var seen by remember { mutableIntStateOf(table.feedbackTick) }
        LaunchedEffect(table.feedbackTick) {
            if (table.feedbackTick != seen) {
                if (table.prefs.haptics) haptic.performHapticFeedback(HapticFeedbackType.Confirm)
                if (tap != null) pool?.play(tap, .40f, .40f, 1, 0, 1f)
                seen = table.feedbackTick
            }
        }
    }

    override fun onStart() {
        super.onStart()
        table.foreground(true)
    }

    override fun onStop() {
        table.foreground(false)
        super.onStop()
    }
}
