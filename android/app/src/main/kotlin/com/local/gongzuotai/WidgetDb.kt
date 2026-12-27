package com.local.gongzuotai

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import kotlin.math.max

/**
 * 小组件直读本地 SQLite（goaldesk.db）的查询层。
 *
 * 与 Flutter 端 sqflite 共用同一个数据库文件，只做本地读写，不发起任何网络请求。
 * 所有查询都做了列/表存在性判断，兼容尚未完成迁移的老库。
 */
object WidgetDb {

    const val DB_NAME = "goaldesk.db"

    data class TaskRow(
        val id: Int,
        val title: String,
        val status: Int,
        val priority: Int,
        val dueAt: Long?
    )

    data class Stats(
        val total: Int,
        val done: Int,
        val doing: Int,
        val pending: Int,
        val todayDone: Int
    ) {
        val percent: Int
            get() = if (total <= 0) 0 else (done * 100 / total).coerceIn(0, 100)
    }

    private fun openRead(context: Context): SQLiteDatabase? = try {
        val file = context.getDatabasePath(DB_NAME)
        if (file.exists()) {
            SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READONLY)
        } else {
            null
        }
    } catch (e: Exception) {
        null
    }

    private fun openWrite(context: Context): SQLiteDatabase? = try {
        val file = context.getDatabasePath(DB_NAME)
        if (file.exists()) {
            SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READWRITE)
        } else {
            null
        }
    } catch (e: Exception) {
        null
    }

    private fun tableExists(db: SQLiteDatabase, table: String): Boolean {
        var cursor: Cursor? = null
        return try {
            cursor = db.rawQuery(
                "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
                arrayOf(table)
            )
            cursor.moveToFirst()
        } catch (e: Exception) {
            false
        } finally {
            cursor?.close()
        }
    }

    private fun hasColumn(db: SQLiteDatabase, table: String, column: String): Boolean {
        var cursor: Cursor? = null
        return try {
            cursor = db.rawQuery("PRAGMA table_info($table)", null)
            val nameIndex = cursor.getColumnIndex("name")
            var found = false
            while (cursor.moveToNext()) {
                if (nameIndex >= 0 && column.equals(cursor.getString(nameIndex), true)) {
                    found = true
                    break
                }
            }
            found
        } catch (e: Exception) {
            false
        } finally {
            cursor?.close()
        }
    }

    /** 未删除任务的过滤条件；软删除列尚未存在时退化为全量。 */
    private fun liveWhere(db: SQLiteDatabase): String =
        if (hasColumn(db, "tasks", "deleted_at")) "deleted_at IS NULL" else "1 = 1"

    private fun count(db: SQLiteDatabase, sql: String): Int {
        var cursor: Cursor? = null
        return try {
            cursor = db.rawQuery(sql, null)
            if (cursor.moveToFirst()) cursor.getInt(0) else 0
        } catch (e: Exception) {
            0
        } finally {
            cursor?.close()
        }
    }

    fun startOfToday(): Long {
        val cal = Calendar.getInstance()
        cal.set(Calendar.HOUR_OF_DAY, 0)
        cal.set(Calendar.MINUTE, 0)
        cal.set(Calendar.SECOND, 0)
        cal.set(Calendar.MILLISECOND, 0)
        return cal.timeInMillis
    }

    fun stats(context: Context): Stats {
        val db = openRead(context) ?: return Stats(0, 0, 0, 0, 0)
        return try {
            val live = liveWhere(db)
            val total = count(db, "SELECT COUNT(*) FROM tasks WHERE $live")
            val done = count(db, "SELECT COUNT(*) FROM tasks WHERE $live AND status = 2")
            val doing = count(db, "SELECT COUNT(*) FROM tasks WHERE $live AND status = 1")
            val today = startOfToday()
            val todayDone = if (tableExists(db, "task_completions")) {
                count(db, "SELECT COUNT(*) FROM task_completions WHERE completed_at >= $today")
            } else {
                count(
                    db,
                    "SELECT COUNT(*) FROM tasks WHERE $live AND status = 2 AND completed_at >= $today"
                )
            }
            Stats(total, done, doing, max(0, total - done), todayDone)
        } catch (e: Exception) {
            Stats(0, 0, 0, 0, 0)
        } finally {
            db.close()
        }
    }

    /** 待办清单小组件的数据源：未完成、按截止时间与优先级排序。 */
    fun pendingTasks(context: Context, limit: Int = 8): List<TaskRow> {
        val db = openRead(context) ?: return emptyList()
        val rows = ArrayList<TaskRow>()
        return try {
            val live = liveWhere(db)
            val cursor = db.rawQuery(
                "SELECT id, title, status, priority, due_at FROM tasks " +
                    "WHERE $live AND status != 2 " +
                    "ORDER BY CASE WHEN due_at IS NULL THEN 1 ELSE 0 END, due_at ASC, " +
                    "(2 - priority) ASC, sort_order ASC LIMIT $limit",
                null
            )
            cursor.use { c ->
                while (c.moveToNext()) {
                    rows.add(
                        TaskRow(
                            id = c.getInt(0),
                            title = c.getString(1) ?: "未命名任务",
                            status = c.getInt(2),
                            priority = c.getInt(3),
                            dueAt = if (c.isNull(4)) null else c.getLong(4)
                        )
                    )
                }
            }
            rows
        } catch (e: Exception) {
            rows
        } finally {
            db.close()
        }
    }

    /**
     * 小组件/通知里直接勾选完成：与 Flutter 端 updateTask 保持同样的写入口径
     * （status=2、completed_at、updated_at，并补一条完成流水）。
     */
    fun completeTask(context: Context, taskId: Int): Boolean {
        val db = openWrite(context) ?: return false
        return try {
            val now = System.currentTimeMillis()
            val values = ContentValues().apply {
                put("status", 2)
                put("completed_at", now)
                put("updated_at", now)
            }
            db.update("tasks", values, "id = ?", arrayOf(taskId.toString()))
            if (tableExists(db, "task_completions")) {
                db.execSQL(
                    "INSERT INTO task_completions(task_id, task_title, project_id, completed_at) " +
                        "SELECT id, title, project_id, ? FROM tasks WHERE id = ?",
                    arrayOf<Any>(now, taskId)
                )
            }
            true
        } catch (e: Exception) {
            false
        } finally {
            db.close()
        }
    }

    /** 今日某个习惯的进度（供通知正文与习惯小组件使用）。 */
    data class HabitProgress(
        val id: Int,
        val title: String,
        val target: Double,
        val value: Double,
        val unit: String?,
        val negative: Boolean
    ) {
        val done: Boolean
            get() = if (negative) value <= target else value >= target

        fun valueText(): String = trimNumber(value)

        fun targetText(): String = trimNumber(target)

        /** 小组件行尾的进度文案；单次习惯未完成时不显示，避免噪音。 */
        fun progressText(): String = when {
            negative -> if (done) "已达标" else "未达标"
            target > 1 -> buildString {
                append(valueText())
                append('/')
                append(targetText())
                if (!unit.isNullOrBlank()) append(" $unit")
                if (done) append(" ✓")
            }
            done -> "已完成"
            else -> ""
        }
    }

    private fun trimNumber(raw: Double): String {
        val rounded = Math.round(raw * 10.0) / 10.0
        return if (rounded % 1.0 == 0.0) rounded.toInt().toString()
        else String.format(Locale.US, "%.1f", rounded)
    }

    /** 与 Flutter 端 dayKey 一致的 YYYY-MM-DD。 */
    fun dayKey(millis: Long = System.currentTimeMillis()): String =
        SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(millis))

    fun habitProgress(context: Context, habitId: Int): HabitProgress? {
        val db = openRead(context) ?: return null
        return try {
            if (!tableExists(db, "habits")) return null
            val live = if (hasColumn(db, "habits", "deleted_at")) "h.deleted_at IS NULL" else "1 = 1"
            val logJoin = if (tableExists(db, "habit_logs")) {
                val logLive = if (hasColumn(db, "habit_logs", "deleted_at")) {
                    "AND l.deleted_at IS NULL"
                } else {
                    ""
                }
                "LEFT JOIN habit_logs l ON l.habit_id = h.id AND l.log_date = ? $logLive"
            } else {
                ""
            }
            val args = if (logJoin.isEmpty()) arrayOf(habitId.toString())
            else arrayOf(dayKey(), habitId.toString())
            val cursor = db.rawQuery(
                "SELECT h.id, h.title, h.target_count, h.direction, h.negative_target, h.unit, " +
                    "COALESCE(l.value, 0) FROM habits h $logJoin WHERE h.id = ? AND $live",
                args
            )
            cursor.use { c ->
                if (!c.moveToFirst()) return null
                val negative = c.getString(3) == "negative"
                val rawTarget = if (negative && !c.isNull(4)) {
                    c.getDouble(4)
                } else {
                    c.getDouble(2)
                }
                HabitProgress(
                    id = c.getInt(0),
                    title = c.getString(1) ?: "习惯",
                    target = rawTarget.coerceAtLeast(0.0),
                    value = c.getDouble(6),
                    unit = if (c.isNull(5)) null else c.getString(5),
                    negative = negative
                )
            }
        } catch (e: Exception) {
            null
        } finally {
            db.close()
        }
    }

    /**
     * 通知 / 小组件里的「已完成」：直接写 habit_logs，口径与 Flutter 端
     * checkHabitForDate 一致 —— 同日累加 value，正向习惯封顶 target_count，
     * 反向习惯不封顶；UNIQUE(habit_id, log_date) 冲突时覆盖原行。
     */
    fun checkHabit(context: Context, habitId: Int, amount: Double = 1.0): Boolean {
        val db = openWrite(context) ?: return false
        return try {
            if (!tableExists(db, "habits") || !tableExists(db, "habit_logs")) return false
            val now = System.currentTimeMillis()
            val today = dayKey(now)
            var target = 1.0
            var negative = false
            val habitsDeleted = hasColumn(db, "habits", "deleted_at")
            db.rawQuery(
                "SELECT target_count, direction, negative_target, title" +
                    (if (habitsDeleted) ", deleted_at" else "") +
                    " FROM habits WHERE id = ?",
                arrayOf(habitId.toString())
            ).use { c ->
                if (!c.moveToFirst()) return false
                if (habitsDeleted && !c.isNull(4)) return false
                target = c.getDouble(0).coerceAtLeast(1.0)
                negative = c.getString(1) == "negative"
                if (negative && !c.isNull(2)) target = c.getDouble(2)
            }

            val logsDeleted = hasColumn(db, "habit_logs", "deleted_at")
            var existingId = -1
            var existing = 0.0
            db.rawQuery(
                "SELECT id, value FROM habit_logs WHERE habit_id = ? AND log_date = ?",
                arrayOf(habitId.toString(), today)
            ).use { c ->
                if (c.moveToFirst()) {
                    existingId = c.getInt(0)
                    existing = if (c.isNull(1)) 0.0 else c.getDouble(1)
                }
            }
            val next = if (negative) existing + amount
            else minOf(existing + amount, target.coerceAtLeast(1.0))

            val values = ContentValues().apply {
                put("value", next)
                put("updated_at", now)
                if (logsDeleted) putNull("deleted_at")
            }
            if (existingId > 0) {
                db.update("habit_logs", values, "id = ?", arrayOf(existingId.toString()))
            } else {
                values.put("habit_id", habitId)
                values.put("log_date", today)
                values.put("created_at", now)
                db.insert("habit_logs", null, values)
            }
            true
        } catch (e: Exception) {
            false
        } finally {
            db.close()
        }
    }

    /**
     * 习惯小组件的今日列表：未归档、未删除、已开始（start_date <= 今天）。
     * 未完成的排在前面，完成后再打卡的视觉反馈会立刻体现在顺序上。
     */
    fun todayHabits(context: Context): List<HabitProgress> {
        val db = openRead(context) ?: return emptyList()
        val rows = ArrayList<HabitProgress>()
        return try {
            if (!tableExists(db, "habits")) return emptyList()
            val live = if (hasColumn(db, "habits", "deleted_at")) {
                "h.deleted_at IS NULL"
            } else {
                "1 = 1"
            }
            val archived = if (hasColumn(db, "habits", "archived")) {
                "AND h.archived = 0"
            } else {
                ""
            }
            val started = if (hasColumn(db, "habits", "start_date")) {
                "AND (h.start_date IS NULL OR h.start_date = '' OR h.start_date <= ?)"
            } else {
                ""
            }
            val logJoin = if (tableExists(db, "habit_logs")) {
                val logLive = if (hasColumn(db, "habit_logs", "deleted_at")) {
                    "AND l.deleted_at IS NULL"
                } else {
                    ""
                }
                "LEFT JOIN habit_logs l ON l.habit_id = h.id AND l.log_date = ? $logLive"
            } else {
                ""
            }
            val args = ArrayList<String>()
            if (logJoin.isNotEmpty()) args.add(dayKey())
            if (started.isNotEmpty()) args.add(dayKey())

            db.rawQuery(
                "SELECT h.id, h.title, h.target_count, h.direction, h.negative_target, " +
                    "h.unit, COALESCE(l.value, 0) FROM habits h $logJoin " +
                    "WHERE $live $archived $started",
                args.toTypedArray()
            ).use { c ->
                while (c.moveToNext()) {
                    val negative = c.getString(3) == "negative"
                    val rawTarget = if (negative && !c.isNull(4)) c.getDouble(4)
                    else c.getDouble(2)
                    rows.add(
                        HabitProgress(
                            id = c.getInt(0),
                            title = c.getString(1) ?: "习惯",
                            target = rawTarget.coerceAtLeast(0.0),
                            value = c.getDouble(6),
                            unit = if (c.isNull(5)) null else c.getString(5),
                            negative = negative
                        )
                    )
                }
            }
            rows.sortWith(
                compareBy<HabitProgress> { if (it.done) 1 else 0 }.thenBy { it.id }
            )
            rows
        } catch (e: Exception) {
            rows
        } finally {
            db.close()
        }
    }

    /** 早间摘要 / 晚间回顾的数据源。 */
    data class Digest(
        val tasksToday: Int,
        val habitsPending: Int,
        val overdue: Int,
        val todayDone: Int,
    )

    fun digest(context: Context): Digest {
        val db = openRead(context) ?: return Digest(0, 0, 0, 0)
        return try {
            val live = liveWhere(db)
            val today = startOfToday()
            val oneDay = 24 * 60 * 60 * 1000L
            val tomorrow = today + oneDay
            val tasksToday = count(
                db,
                "SELECT COUNT(*) FROM tasks WHERE $live AND status != 2 AND " +
                    "((due_at IS NOT NULL AND due_at < $tomorrow) OR created_at >= $today)"
            )
            val overdue = count(
                db,
                "SELECT COUNT(*) FROM tasks WHERE $live AND status != 2 AND " +
                    "due_at IS NOT NULL AND due_at < $today"
            )
            val todayDone = count(
                db,
                "SELECT COUNT(*) FROM tasks WHERE $live AND status = 2 AND " +
                    "completed_at >= $today"
            )
            Digest(tasksToday, pendingHabitCount(db), overdue, todayDone)
        } catch (e: Exception) {
            Digest(0, 0, 0, 0)
        } finally {
            db.close()
        }
    }

    private fun pendingHabitCount(db: SQLiteDatabase): Int {
        if (!tableExists(db, "habits")) return 0
        val live = if (hasColumn(db, "habits", "deleted_at")) "h.deleted_at IS NULL" else "1 = 1"
        val archived = if (hasColumn(db, "habits", "archived")) "AND h.archived = 0" else ""
        val logLive = if (hasColumn(db, "habit_logs", "deleted_at")) {
            "AND l.deleted_at IS NULL"
        } else {
            ""
        }
        val logJoin = if (tableExists(db, "habit_logs")) {
            "LEFT JOIN habit_logs l ON l.habit_id = h.id AND l.log_date = ? $logLive"
        } else {
            ""
        }
        val args = if (logJoin.isEmpty()) null else arrayOf(dayKey())
        var pending = 0
        db.rawQuery(
            "SELECT h.target_count, h.direction, h.negative_target, COALESCE(l.value, 0) " +
                "FROM habits h $logJoin WHERE $live $archived",
            args
        ).use { c ->
            while (c.moveToNext()) {
                val negative = c.getString(1) == "negative"
                val target = if (negative && !c.isNull(2)) c.getDouble(2)
                else c.getDouble(0)
                val value = c.getDouble(3)
                val done = if (negative) value <= target else value >= target
                if (!done) pending++
            }
        }
        return pending
    }

    // ------------------------------------------------------------ 全局面板

    data class WidgetOption(val id: Int, val title: String)

    /** 4×4 全局面板的一次查询结果，避免 Provider 里逐项查库。 */
    data class PanelData(
        val taskDone: Int,
        val taskTotal: Int,
        val habitDone: Int,
        val habitTotal: Int,
        val overdue: Int,
        val trend: List<Int>
    ) {
        val taskPercent: Int
            get() = if (taskTotal <= 0) 0 else (taskDone * 100 / taskTotal).coerceIn(0, 100)

        val habitPercent: Int
            get() = if (habitTotal <= 0) 0 else (habitDone * 100 / habitTotal).coerceIn(0, 100)
    }

    private const val ONE_DAY = 24 * 60 * 60 * 1000L

    /** 配置页的候选项目；项目没有「已完成」概念，只按排序取全部。 */
    fun projects(context: Context): List<WidgetOption> {
        val db = openRead(context) ?: return emptyList()
        val rows = ArrayList<WidgetOption>()
        return try {
            if (!tableExists(db, "projects")) return emptyList()
            val live = if (hasColumn(db, "projects", "deleted_at")) "WHERE deleted_at IS NULL" else ""
            db.rawQuery(
                "SELECT id, name FROM projects $live ORDER BY sort_order ASC, id ASC",
                null
            ).use { c ->
                while (c.moveToNext()) {
                    rows.add(WidgetOption(c.getInt(0), c.getString(1) ?: "未命名项目"))
                }
            }
            rows
        } catch (e: Exception) {
            rows
        } finally {
            db.close()
        }
    }

    /** 配置页的候选习惯：只列未删除、未归档的。 */
    fun habitOptions(context: Context): List<WidgetOption> {
        val db = openRead(context) ?: return emptyList()
        val rows = ArrayList<WidgetOption>()
        return try {
            if (!tableExists(db, "habits")) return emptyList()
            val live = if (hasColumn(db, "habits", "deleted_at")) "deleted_at IS NULL" else "1 = 1"
            val archived = if (hasColumn(db, "habits", "archived")) "AND archived = 0" else ""
            db.rawQuery(
                "SELECT id, title FROM habits WHERE $live $archived ORDER BY id ASC",
                null
            ).use { c ->
                while (c.moveToNext()) {
                    rows.add(WidgetOption(c.getInt(0), c.getString(1) ?: "习惯"))
                }
            }
            rows
        } catch (e: Exception) {
            rows
        } finally {
            db.close()
        }
    }

    /** IN 过滤片段；集合为空表示「全部」，直接返回空串。 */
    private fun idFilter(column: String, ids: Set<Int>): String =
        if (ids.isEmpty()) "" else " AND $column IN (${ids.joinToString(",")})"

    fun panelData(
        context: Context,
        projectIds: Set<Int>,
        habitIds: Set<Int>
    ): PanelData {
        val empty = PanelData(0, 0, 0, 0, 0, List(7) { 0 })
        val db = openRead(context) ?: return empty
        return try {
            val live = liveWhere(db)
            val today = startOfToday()
            val tomorrow = today + ONE_DAY
            val projectFilter = idFilter("project_id", projectIds)

            // 任务进度口径与 App 的 todayRate 一致：优先算「今天到期」的任务，
            // 今天没有到期任务时回落到全部任务的完成率。
            var total = count(
                db,
                "SELECT COUNT(*) FROM tasks WHERE $live AND " +
                    "due_at IS NOT NULL AND due_at >= $today AND due_at < $tomorrow $projectFilter"
            )
            var done = count(
                db,
                "SELECT COUNT(*) FROM tasks WHERE $live AND status = 2 AND " +
                    "due_at IS NOT NULL AND due_at >= $today AND due_at < $tomorrow $projectFilter"
            )
            if (total == 0) {
                total = count(db, "SELECT COUNT(*) FROM tasks WHERE $live $projectFilter")
                done = count(
                    db,
                    "SELECT COUNT(*) FROM tasks WHERE $live AND status = 2 $projectFilter"
                )
            }

            val overdue = count(
                db,
                "SELECT COUNT(*) FROM tasks WHERE $live AND status != 2 AND " +
                    "due_at IS NOT NULL AND due_at < $today $projectFilter"
            )

            val habit = habitSummary(db, habitIds)
            PanelData(done, total, habit.first, habit.second, overdue, trend(db, projectIds))
        } catch (e: Exception) {
            empty
        } finally {
            db.close()
        }
    }

    /** 今日习惯的完成数与总数（未开始/已归档的不计入）。 */
    private fun habitSummary(db: SQLiteDatabase, habitIds: Set<Int>): Pair<Int, Int> {
        if (!tableExists(db, "habits")) return 0 to 0
        val live = if (hasColumn(db, "habits", "deleted_at")) "h.deleted_at IS NULL" else "1 = 1"
        val archived = if (hasColumn(db, "habits", "archived")) "AND h.archived = 0" else ""
        val started = if (hasColumn(db, "habits", "start_date")) {
            "AND (h.start_date IS NULL OR h.start_date = '' OR h.start_date <= ?)"
        } else {
            ""
        }
        val logLive = if (hasColumn(db, "habit_logs", "deleted_at")) {
            "AND l.deleted_at IS NULL"
        } else {
            ""
        }
        val logJoin = if (tableExists(db, "habit_logs")) {
            "LEFT JOIN habit_logs l ON l.habit_id = h.id AND l.log_date = ? $logLive"
        } else {
            ""
        }
        val args = ArrayList<String>()
        if (logJoin.isNotEmpty()) args.add(dayKey())
        if (started.isNotEmpty()) args.add(dayKey())
        val filter = idFilter("h.id", habitIds)

        var total = 0
        var done = 0
        db.rawQuery(
            "SELECT h.target_count, h.direction, h.negative_target, COALESCE(l.value, 0) " +
                "FROM habits h $logJoin WHERE $live $archived $started $filter",
            args.toTypedArray()
        ).use { c ->
            while (c.moveToNext()) {
                total++
                val negative = c.getString(1) == "negative"
                val target = if (negative && !c.isNull(2)) c.getDouble(2) else c.getDouble(0)
                val value = c.getDouble(3)
                val isDone = if (negative) value <= target else value >= target
                if (isDone) done++
            }
        }
        return done to total
    }

    /** 最近 7 天（含今天）的任务完成数，供全局面板的趋势柱图使用。 */
    private fun trend(db: SQLiteDatabase, projectIds: Set<Int>): List<Int> {
        if (!tableExists(db, "task_completions")) return List(7) { 0 }
        val filter = idFilter("project_id", projectIds)
        val today = startOfToday()
        val result = ArrayList<Int>(7)
        for (offset in 6 downTo 0) {
            val from = today - offset * ONE_DAY
            val to = from + ONE_DAY
            result.add(
                count(
                    db,
                    "SELECT COUNT(*) FROM task_completions WHERE " +
                        "completed_at >= $from AND completed_at < $to" + filter
                )
            )
        }
        return result
    }

    /** 优先级色统一定义在 res/values/colors.xml，避免色值散落在 Kotlin 代码里。 */
    fun priorityColor(context: Context, priority: Int): Int = when (priority) {
        0 -> context.getColor(R.color.priority_low)
        2 -> context.getColor(R.color.priority_high)
        else -> context.getColor(R.color.priority_medium)
    }

    fun dueLabel(dueAt: Long?): String {
        if (dueAt == null) return ""
        val now = System.currentTimeMillis()
        if (dueAt < now) return "逾期"
        val today = startOfToday()
        val oneDay = 24 * 60 * 60 * 1000L
        val date = Date(dueAt)
        return when {
            dueAt < today + oneDay -> "今天 " + SimpleDateFormat("HH:mm", Locale.CHINA).format(date)
            dueAt < today + 2 * oneDay -> "明天 " + SimpleDateFormat("HH:mm", Locale.CHINA).format(date)
            else -> SimpleDateFormat("M月d日", Locale.CHINA).format(date)
        }
    }
}
