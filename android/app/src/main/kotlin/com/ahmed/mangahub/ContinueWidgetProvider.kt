package com.ahmed.mangahub

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.widget.RemoteViews
import java.io.File

/// ويدجت «أكمل القراءة»: غلاف آخر عمل وموضعه، والضغط يفتح القارئ مباشرة.
/// البيانات يكتبها التطبيق في SharedPreferences عند كل تقدم قراءة.
class ContinueWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        manager: AppWidgetManager,
        ids: IntArray
    ) {
        for (id in ids) updateOne(context, manager, id)
    }

    companion object {
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, ContinueWidgetProvider::class.java)
            )
            for (id in ids) updateOne(context, manager, id)
        }

        private fun updateOne(
            context: Context,
            manager: AppWidgetManager,
            id: Int
        ) {
            val prefs = context.getSharedPreferences(
                "FlutterSharedPreferences", Context.MODE_PRIVATE
            )
            val title = prefs.getString("flutter.widget_title", null)
            val position = prefs.getString("flutter.widget_position", null)
            val coverPath = prefs.getString("flutter.widget_cover_path", null)
            val mangaKey = prefs.getString("flutter.widget_manga_key", null)
            val chapterUrl = prefs.getString("flutter.widget_chapter_url", null)

            val views = RemoteViews(context.packageName, R.layout.widget_continue)
            if (!title.isNullOrEmpty()) {
                views.setTextViewText(R.id.widget_title, title)
            }
            if (!position.isNullOrEmpty()) {
                views.setTextViewText(R.id.widget_position, position)
            }
            if (!coverPath.isNullOrEmpty()) {
                val file = File(coverPath)
                if (file.exists()) {
                    // تصغير الغلاف: Bitmap كامل الحجم قد يتجاوز حد
                    // معاملة RemoteViews ويسقط الودجت.
                    val bounds = BitmapFactory.Options().apply {
                        inJustDecodeBounds = true
                    }
                    BitmapFactory.decodeFile(coverPath, bounds)
                    var sample = 1
                    while (bounds.outWidth / (sample * 2) >= 256 &&
                        bounds.outHeight / (sample * 2) >= 256) {
                        sample *= 2
                    }
                    val bitmap = BitmapFactory.decodeFile(
                        coverPath,
                        BitmapFactory.Options().apply {
                            inSampleSize = sample
                        })
                    if (bitmap != null) {
                        views.setImageViewBitmap(R.id.widget_cover, bitmap)
                    }
                }
            }
            val intent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
                if (!mangaKey.isNullOrEmpty()) {
                    putExtra("openMangaKey", mangaKey)
                    putExtra("openChapterUrl", chapterUrl ?: "")
                }
            }
            val pending = PendingIntent.getActivity(
                context, id, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_root, pending)
            manager.updateAppWidget(id, views)
        }
    }
}
