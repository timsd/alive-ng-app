package com.alive.alivengandroidapp

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RectF
import android.graphics.Shader
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.widget.RemoteViews
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * Crash-safe, resizable Android Home Screen Widget displaying ALIVE Nigeria's
 * Daily Verse (with optional Bible Game streak & points badge).
 *
 * All launcher/widget calls are wrapped in try/catch so OEM launcher quirks
 * (MIUI, HiOS, OneUI, older Android versions) can never crash the app or home
 * screen.
 */
class DailyVerseWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateSingleWidget(context, appWidgetManager, appWidgetId, null)
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        updateSingleWidget(context, appWidgetManager, appWidgetId, newOptions)
    }

    companion object {
        private const val TAG = "DailyVerseWidget"
        const val PREFS_NAME = "alive_daily_verse_widget"
        const val KEY_VERSE = "verse"
        const val KEY_REFERENCE = "reference"
        const val KEY_TRANSLATION = "translation"
        const val KEY_STREAK = "streak"
        const val KEY_POINTS = "points"
        const val KEY_DATE = "date_key"

        // Built-in offline fallback verses so the widget always displays a fresh
        // Scripture even after midnight before the user opens the app.
        private val FALLBACK_VERSES = listOf(
            Triple(
                "The LORD is my shepherd; I shall not want.",
                "Psalms 23:1",
                "KJV"
            ),
            Triple(
                "Trust in the LORD with all thine heart; and lean not unto thine own understanding.",
                "Proverbs 3:5",
                "KJV"
            ),
            Triple(
                "Thy word is a lamp unto my feet, and a light unto my path.",
                "Psalms 119:105",
                "KJV"
            ),
            Triple(
                "I can do all things through Christ which strengtheneth me.",
                "Philippians 4:13",
                "KJV"
            ),
            Triple(
                "Be strong and of a good courage; be not afraid, neither be thou dismayed: for the LORD thy God is with thee whithersoever thou goest.",
                "Joshua 1:9",
                "KJV"
            ),
            Triple(
                "For God so loved the world, that he gave his only begotten Son, that whosoever believeth in him should not perish, but have everlasting life.",
                "John 3:16",
                "KJV"
            ),
            Triple(
                "And we know that all things work together for good to them that love God, to them who are the called according to his purpose.",
                "Romans 8:28",
                "KJV"
            ),
            Triple(
                "But they that wait upon the LORD shall renew their strength; they shall mount up with wings as eagles.",
                "Isaiah 40:31",
                "KJV"
            ),
            Triple(
                "Be careful for nothing; but in every thing by prayer and supplication with thanksgiving let your requests be made known unto God.",
                "Philippians 4:6",
                "KJV"
            ),
            Triple(
                "The LORD bless thee, and keep thee: The LORD make his face shine upon thee, and be gracious unto thee.",
                "Numbers 6:24-25",
                "KJV"
            ),
            Triple(
                "Commit thy way unto the LORD; trust also in him; and he shall bring it to pass.",
                "Psalms 37:5",
                "KJV"
            ),
            Triple(
                "For I know the thoughts that I think toward you, saith the LORD, thoughts of peace, and not of evil, to give you an expected end.",
                "Jeremiah 29:11",
                "KJV"
            ),
            Triple(
                "The name of the LORD is a strong tower: the righteous runneth into it, and is safe.",
                "Proverbs 18:10",
                "KJV"
            ),
            Triple(
                "Rejoice in the Lord alway: and again I say, Rejoice.",
                "Philippians 4:4",
                "KJV"
            )
        )

        fun saveWidgetData(
            context: Context,
            verse: String,
            reference: String,
            translation: String,
            streak: Int,
            points: Int,
            dateKey: String
        ) {
            try {
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                prefs.edit()
                    .putString(KEY_VERSE, verse)
                    .putString(KEY_REFERENCE, reference)
                    .putString(KEY_TRANSLATION, translation)
                    .putInt(KEY_STREAK, streak)
                    .putInt(KEY_POINTS, points)
                    .putString(KEY_DATE, dateKey)
                    .apply()
            } catch (e: Exception) {
                Log.w(TAG, "Could not persist widget data", e)
            }
        }

        fun refreshAllWidgets(context: Context) {
            try {
                val manager = AppWidgetManager.getInstance(context) ?: return
                val component = ComponentName(context, DailyVerseWidgetProvider::class.java)
                val ids = manager.getAppWidgetIds(component)
                if (ids == null || ids.isEmpty()) return
                for (id in ids) {
                    updateSingleWidget(context, manager, id, null)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Could not refresh Daily Verse widgets", e)
            }
        }

        private fun todayKey(): String {
            return SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())
        }

        private fun updateSingleWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int,
            optionsOverride: Bundle?
        ) {
            try {
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                val savedDate = prefs.getString(KEY_DATE, "") ?: ""
                val savedVerse = prefs.getString(KEY_VERSE, "")?.trim() ?: ""
                val savedRef = prefs.getString(KEY_REFERENCE, "")?.trim() ?: ""
                val savedTranslation = prefs.getString(KEY_TRANSLATION, "KJV")?.trim() ?: "KJV"
                val streak = prefs.getInt(KEY_STREAK, 0)
                val points = prefs.getInt(KEY_POINTS, 0)

                val useSaved = savedVerse.isNotEmpty() && savedRef.isNotEmpty() &&
                    (savedDate.isEmpty() || savedDate == todayKey())

                val verseText: String
                val reference: String
                val translation: String
                if (useSaved) {
                    verseText = savedVerse
                    reference = savedRef
                    translation = if (savedTranslation.isNotEmpty()) savedTranslation else "KJV"
                } else {
                    val dayOfYear = Calendar.getInstance().get(Calendar.DAY_OF_YEAR)
                    val fallback = FALLBACK_VERSES[dayOfYear % FALLBACK_VERSES.size]
                    verseText = fallback.first
                    reference = fallback.second
                    translation = fallback.third
                }

                val views = RemoteViews(context.packageName, R.layout.daily_verse_widget)
                views.setTextViewText(R.id.widget_reference, "$reference • $translation")
                views.setTextViewText(R.id.widget_verse_text, "\"$verseText\"")

                val statsText = if (streak > 0 || points > 0) {
                    "🔥 $streak  ⚡ $points"
                } else {
                    ""
                }
                views.setTextViewText(R.id.widget_stats, statsText)

                // Adapt layout cleanly for single-row, double-row, and triple-row Pixel sizes
                val options = optionsOverride ?: try {
                    appWidgetManager.getAppWidgetOptions(appWidgetId)
                } catch (_: Exception) {
                    null
                }
                val minHeightDp = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 110) ?: 110
                val isSingleRow = minHeightDp < 95
                val dynamicMaxLines = when {
                    minHeightDp >= 250 -> 12
                    minHeightDp >= 175 -> 8
                    minHeightDp >= 95 -> 4
                    else -> 2
                }
                views.setInt(R.id.widget_verse_text, "setMaxLines", dynamicMaxLines)
                views.setViewVisibility(
                    R.id.widget_footer,
                    if (isSingleRow) android.view.View.GONE else android.view.View.VISIBLE
                )

                val minWidthDp = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 280) ?: 280
                val safeWidthDp = minWidthDp.coerceAtLeast(180)
                val safeHeightDp = minHeightDp.coerceAtLeast(56)
                try {
                    val ticketBmp = buildTicketBackgroundBitmap(
                        widthDp = safeWidthDp,
                        heightDp = safeHeightDp,
                    )
                    views.setImageViewBitmap(R.id.widget_bg_image, ticketBmp)
                } catch (bmpErr: Exception) {
                    Log.w(TAG, "Ticket bitmap skipped; using drawable fallback", bmpErr)
                    views.setImageViewResource(R.id.widget_bg_image, R.drawable.daily_verse_widget_bg)
                }

                // Launch app when user taps the widget
                val launchIntent = Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                }
                val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                } else {
                    PendingIntent.FLAG_UPDATE_CURRENT
                }
                val pendingIntent = PendingIntent.getActivity(context, 4201, launchIntent, flags)
                views.setOnClickPendingIntent(R.id.widget_root, pendingIntent)

                try {
                    appWidgetManager.updateAppWidget(appWidgetId, views)
                } catch (ipcErr: Exception) {
                    // Binder TransactionTooLargeException safety net: drop bitmap and use XML drawable
                    Log.w(TAG, "updateAppWidget with bitmap failed; retrying with drawable", ipcErr)
                    views.setImageViewResource(R.id.widget_bg_image, R.drawable.daily_verse_widget_bg)
                    appWidgetManager.updateAppWidget(appWidgetId, views)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Error updating Daily Verse widget $appWidgetId", e)
            }
        }

        private fun buildTicketBackgroundBitmap(
            widthDp: Int,
            heightDp: Int
        ): Bitmap {
            // Keep bitmap strictly below Android's 1 MB RemoteViews Binder IPC limit
            // (~520x260 ARGB_8888 = ~540 KB max) while preserving exact aspect ratio
            // and transparent top/bottom semicircle ticket cutouts.
            val aspectScale = minOf(520f / widthDp.toFloat(), 260f / heightDp.toFloat(), 1.5f)
                .coerceAtLeast(0.75f)
            val w = (widthDp * aspectScale).toInt().coerceIn(220, 520)
            val h = (heightDp * aspectScale).toInt().coerceIn(72, 260)
            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)

            val cornerR = 18f * aspectScale
            val strokeW = (1.2f * aspectScale).coerceAtLeast(1f)
            val halfStroke = strokeW / 2f
            val notchR = 8f * aspectScale
            // Align notch center with the 16dp perforation divider right before the 92dp right stub
            val notchCenterX = (w - (92f + 8f) * aspectScale)
                .coerceIn(cornerR + notchR + 4f, w - cornerR - notchR - 4f)

            val outerRect = RectF(halfStroke, halfStroke, w - halfStroke, h - halfStroke)
            val ticketPath = Path().apply {
                addRoundRect(outerRect, cornerR, cornerR, Path.Direction.CW)
            }
            val topNotchPath = Path().apply {
                addCircle(notchCenterX, 0f, notchR, Path.Direction.CW)
            }
            val bottomNotchPath = Path().apply {
                addCircle(notchCenterX, h.toFloat(), notchR, Path.Direction.CW)
            }
            ticketPath.op(topNotchPath, Path.Op.DIFFERENCE)
            ticketPath.op(bottomNotchPath, Path.Op.DIFFERENCE)

            val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.FILL
                shader = LinearGradient(
                    0f, 0f, w.toFloat(), h.toFloat(),
                    Color.parseColor("#0D1F1A"),
                    Color.parseColor("#111827"),
                    Shader.TileMode.CLAMP
                )
            }
            canvas.drawPath(ticketPath, bgPaint)

            // Crisp gold border tracing outer corners AND both semicircle notches
            val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = strokeW
                color = Color.parseColor("#33FACC15")
            }
            canvas.drawPath(ticketPath, strokePaint)

            // Ensure notch interiors stay 100% alpha=0 transparent
            val clearPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR)
            }
            canvas.drawCircle(notchCenterX, 0f, (notchR - halfStroke).coerceAtLeast(1f), clearPaint)
            canvas.drawCircle(notchCenterX, h.toFloat(), (notchR - halfStroke).coerceAtLeast(1f), clearPaint)

            return bmp
        }
    }
}
