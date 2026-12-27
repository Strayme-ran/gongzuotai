package com.local.gongzuotai

import android.content.Context

/**
 * 统一刷新全部桌面小组件；调用方只需关心「数据变了」。
 *
 * 每次写完库（App 内或小组件内）都全量刷新：小组件数量很少，
 * 逐项判断谁受影响反而更容易漏刷。
 */
object WidgetRefresher {
    fun refresh(context: Context) {
        try {
            OverviewWidgetProvider.refresh(context)
            TaskListWidgetProvider.refresh(context)
            HabitWidgetProvider.refresh(context)
        } catch (_: Exception) {
            // 小组件刷新失败不影响主流程。
        }
    }
}
