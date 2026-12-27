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
 * 4×2 今日习惯小组件：列表可滚动，点行尾圆环直接打卡。
 * 打卡通过广播回写 habit_logs（见 [ACTION_CHECK]），随后刷新全部小组件，
 * 保证桌面进度和 App 内状态同源。
 */
class HabitWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        appWidgetIds.forEach { bind(context, appWidgetManager, it) }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_CHECK) {
            val habitId = intent.getIntExtra(EXTRA_HABIT_ID, -1)
            if (habitId > 0 && WidgetDb.checkHabit(context, habitId)) {
                WidgetRefresher.refresh(context)
            }
            return
        }
        super.onReceive(context, intent)
    }

    companion object {
        const val ACTION_CHECK = "com.local.gongzuotai.ACTION_WIDGET_HABIT_CHECK"
        const val EXTRA_HABIT_ID = "widget_habit_id"

        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, HabitWidgetProvider::class.java)
            )
            if (ids.isEmpty()) return
            ids.forEach { id ->
                manager.notifyAppWidgetViewDataChanged(id, R.id.widget_habit_list)
                bind(context, manager, id)
            }
        }

        fun bind(context: Context, manager: AppWidgetManager, widgetId: Int) {
            val views = RemoteViews(context.packageName, R.layout.widget_habit_list)
            val serviceIntent = Intent(context, HabitWidgetService::class.java).apply {
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
                data = Uri.parse(toUri(Intent.URI_INTENT_SCHEME))
            }
            views.setRemoteAdapter(R.id.widget_habit_list, serviceIntent)
            views.setEmptyView(R.id.widget_habit_list, R.id.widget_habit_empty)

            val habits = WidgetDb.todayHabits(context)
            val done = habits.count { it.done }
            views.setTextViewText(
                R.id.widget_habit_count,
                if (habits.isEmpty()) "暂无" else "$done/${habits.size} 已完成"
            )

            val open = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(MainActivity.EXTRA_SHORTCUT, "habits")
            }
            views.setOnClickPendingIntent(
                R.id.widget_habit_header,
                PendingIntent.getActivity(
                    context,
                    7202,
                    open,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            )
            manager.notifyAppWidgetViewDataChanged(widgetId, R.id.widget_habit_list)
            manager.updateAppWidget(widgetId, views)
        }
    }
}
