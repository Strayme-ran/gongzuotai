package com.local.gongzuotai

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService

/** 今日习惯小组件的列表数据工厂，数据直读本地 SQLite。 */
class HabitWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory = HabitWidgetFactory(
        applicationContext,
        intent.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID
        )
    )
}

class HabitWidgetFactory(
    private val context: Context,
    private val widgetId: Int
) : RemoteViewsService.RemoteViewsFactory {

    private var rows: List<WidgetDb.HabitProgress> = emptyList()

    override fun onCreate() {}

    override fun onDataSetChanged() {
        rows = WidgetDb.todayHabits(context)
    }

    override fun onDestroy() {
        rows = emptyList()
    }

    override fun getCount(): Int = rows.size

    override fun getViewAt(position: Int): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_habit_row)
        val row = rows.getOrNull(position) ?: return views

        views.setTextViewText(R.id.widget_habit_title, row.title)
        views.setImageViewResource(
            R.id.widget_habit_check,
            if (row.done) R.drawable.ic_widget_habit_done
            else R.drawable.ic_widget_habit_ring
        )

        val progress = row.progressText()
        if (progress.isEmpty()) {
            views.setViewVisibility(R.id.widget_habit_progress, View.GONE)
        } else {
            views.setViewVisibility(R.id.widget_habit_progress, View.VISIBLE)
            views.setTextViewText(R.id.widget_habit_progress, progress)
        }

        // 点圆环：广播回写 habit_logs（同日累加，正向封顶）。
        val check = Intent(context, HabitWidgetProvider::class.java).apply {
            action = HabitWidgetProvider.ACTION_CHECK
            putExtra(HabitWidgetProvider.EXTRA_HABIT_ID, row.id)
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
        }
        views.setOnClickPendingIntent(
            R.id.widget_habit_check,
            PendingIntent.getBroadcast(
                context,
                810000 + row.id,
                check,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        )

        // 点整行：打开应用并跳到习惯页。
        val open = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(MainActivity.EXTRA_SHORTCUT, "habits")
        }
        views.setOnClickPendingIntent(
            R.id.widget_habit_row_root,
            PendingIntent.getActivity(
                context,
                820000 + row.id,
                open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        )
        return views
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount(): Int = 1

    override fun getItemId(position: Int): Long =
        rows.getOrNull(position)?.id?.toLong() ?: position.toLong()

    override fun hasStableIds(): Boolean = true
}
