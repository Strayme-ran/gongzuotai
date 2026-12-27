package com.local.gongzuotai

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/**
 * 2×2 今日概览小组件：显示完成比例、进度条与今日完成数。
 * 点击整卡进入应用；数据由 WidgetRefresher 在任务变化时主动刷新，
 * updatePeriodMillis 30 分钟兜底。
 */
class OverviewWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        appWidgetIds.forEach { updateWidget(context, appWidgetManager, it) }
    }

    companion object {
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, OverviewWidgetProvider::class.java)
            )
            if (ids.isEmpty()) return
            ids.forEach { updateWidget(context, manager, it) }
        }

        fun updateWidget(context: Context, manager: AppWidgetManager, widgetId: Int) {
            val stats = WidgetDb.stats(context)
            val views = RemoteViews(context.packageName, R.layout.widget_overview)
            views.setTextViewText(
                R.id.widget_overview_count,
                "${stats.done}/${stats.total}"
            )
            views.setTextViewText(
                R.id.widget_overview_hint,
                "今日完成 ${stats.todayDone} 项 · 还剩 ${stats.pending} 项"
            )
            views.setProgressBar(R.id.widget_overview_bar, 100, stats.percent, false)

            val open = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val pending = PendingIntent.getActivity(
                context,
                7001,
                open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_overview_root, pending)
            manager.updateAppWidget(widgetId, views)
        }
    }
}
