# Flutter 引擎与插件注册入口
-keep class io.flutter.** { *; }
-dontwarn io.flutter.embedding.**

# sqflite 通过反射调用平台实现
-keep class com.tekartik.sqflite.** { *; }

# WorkManager 通过类名实例化 Worker，必须保留
-keep class com.local.gongzuotai.ReminderWorker { *; }
-keep class androidx.work.** { *; }
-dontwarn androidx.work.**
