package com.local.gongzuotai

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.RemoteViews

/**
 * 4×2 待办清单小组件：列表可滚动，行内可直接勾选完成。
 * 勾选动作通过广播回写 SQLite（见 [TaskListWidgetProvider.ACTION_TOGGLE]）。
 */
class TaskListWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        appWidgetIds.forEach { bind(context, appWidgetManager, it) }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_TOGGLE) {
            val taskId = intent.getIntExtra(EXTRA_TASK_ID, -1)
            if (taskId > 0 && WidgetDb.completeTask(context, taskId)) {
                WidgetRefresher.refresh(context)
            }
            return
        }
        super.onReceive(context, intent)
    }

    companion object {
        const val ACTION_TOGGLE = "com.local.gongzuotai.ACTION_WIDGET_TOGGLE"
        const val EXTRA_TASK_ID = "widget_task_id"

        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, TaskListWidgetProvider::class.java)
            )
            if (ids.isEmpty()) return
            ids.forEach { id ->
                manager.notifyAppWidgetViewDataChanged(id, R.id.widget_task_list)
                bind(context, manager, id)
            }
        }

        fun bind(context: Context, manager: AppWidgetManager, widgetId: Int) {
            val views = RemoteViews(context.packageName, R.layout.widget_task_list)
            val serviceIntent = Intent(context, TaskListWidgetService::class.java).apply {
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
                data = Uri.parse(toUri(Intent.URI_INTENT_SCHEME))
            }
            views.setRemoteAdapter(R.id.widget_task_list, serviceIntent)
            views.setEmptyView(R.id.widget_task_list, R.id.widget_task_empty)

            val open = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            views.setOnClickPendingIntent(
                R.id.widget_task_list_header,
                PendingIntent.getActivity(
                    context,
                    7002,
                    open,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            )
            manager.notifyAppWidgetViewDataChanged(widgetId, R.id.widget_task_list)
            manager.updateAppWidget(widgetId, views)
        }
    }
}
