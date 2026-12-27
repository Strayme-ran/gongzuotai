package com.local.gongzuotai

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService

/** 待办清单小组件的列表数据工厂，数据直读本地 SQLite。 */
class TaskListWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory = TaskListWidgetFactory(
        applicationContext,
        intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
    )
}

class TaskListWidgetFactory(
    private val context: Context,
    private val widgetId: Int
) : RemoteViewsService.RemoteViewsFactory {

    private var rows: List<WidgetDb.TaskRow> = emptyList()

    override fun onCreate() {}

    override fun onDataSetChanged() {
        rows = WidgetDb.pendingTasks(context)
    }

    override fun onDestroy() {
        rows = emptyList()
    }

    override fun getCount(): Int = rows.size

    override fun getViewAt(position: Int): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_task_row)
        val row = rows.getOrNull(position) ?: return views

        views.setTextViewText(R.id.widget_task_title, row.title)
        views.setInt(
            R.id.widget_task_priority,
            "setBackgroundColor",
            WidgetDb.priorityColor(context, row.priority)
        )

        val due = WidgetDb.dueLabel(row.dueAt)
        if (due.isEmpty()) {
            views.setViewVisibility(R.id.widget_task_due, View.GONE)
        } else {
            views.setViewVisibility(R.id.widget_task_due, View.VISIBLE)
            views.setTextViewText(R.id.widget_task_due, due)
        }

        // 行内勾选：广播回写数据库。
        val toggle = Intent(context, TaskListWidgetProvider::class.java).apply {
            action = TaskListWidgetProvider.ACTION_TOGGLE
            putExtra(TaskListWidgetProvider.EXTRA_TASK_ID, row.id)
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
        }
        views.setOnClickPendingIntent(
            R.id.widget_task_check,
            PendingIntent.getBroadcast(
                context,
                row.id,
                toggle,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        )

        // 点击行：打开应用并定位到该任务。
        val open = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(ReminderScheduler.EXTRA_TASK_ID, row.id)
        }
        views.setOnClickPendingIntent(
            R.id.widget_task_row_root,
            PendingIntent.getActivity(
                context,
                20000 + row.id,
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
