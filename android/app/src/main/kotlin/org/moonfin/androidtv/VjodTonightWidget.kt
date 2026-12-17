package org.moonfin.androidtv

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/**
 * VJOD 5.54 : le widget « Ce soir » de l'écran d'accueil du téléphone. Il lit
 * ce que VJOD a mis dans ses préférences (la proposition de la Une) et ouvre
 * VJOD au toucher. VJOD le rafraîchit dès que la Une change.
 */
class VjodTonightWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) manager.updateAppWidget(id, views(context))
    }

    companion object {
        private const val PREFS = "FlutterSharedPreferences"

        fun views(context: Context): RemoteViews {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val title = prefs.getString("flutter.vjod_widget_title", null)
            val line = prefs.getString("flutter.vjod_widget_line", null)
            val v = RemoteViews(context.packageName, R.layout.vjod_tonight_widget)
            if (!title.isNullOrBlank()) v.setTextViewText(R.id.vjod_widget_title, title)
            if (!line.isNullOrBlank()) v.setTextViewText(R.id.vjod_widget_line, line)
            val open = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?: Intent(context, MainActivity::class.java)
            open.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            val pi = PendingIntent.getActivity(
                context, 0x7ce5, open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            v.setOnClickPendingIntent(R.id.vjod_widget_root, pi)
            return v
        }

        /** Appelé par VJOD quand la Une change. */
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, VjodTonightWidget::class.java))
            for (id in ids) manager.updateAppWidget(id, views(context))
        }
    }
}
