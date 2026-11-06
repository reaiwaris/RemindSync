# ─────────────────────────────────────────────────────────────────────────
#  release 构建的 R8 规则
#
#  Flutter 的 release 构建默认开启 R8 压缩（FlutterPlugin.kt 里
#  isMinifyEnabled = true），并且会自动把本文件接进压缩规则——所以这个
#  文件存在即生效，不用改 build.gradle.kts。
#
#  为什么必须有它：flutter_local_notifications 把排好的通知用 Gson 序列化
#  成 JSON 存进 SharedPreferences，等闹钟到点时由
#  ScheduledNotificationReceiver 读回来再显示通知。这些字段只有 Gson 通过
#  反射读写，R8 静态看不见，就把它们整个删掉了。
#
#  后果非常具体，而且只在 release 包上出现：
#
#    · 到点时读回来的通知是空的（channelId、title、body 全是 null）
#    · 显示通知的广播接收器当场抛 NullPointerException
#    · 异常发生在系统广播里，没人接得住 —— 应用进程直接死掉，
#      用户看到的就是「提醒到点的一瞬间应用闪退」，同时通知也发不出来
#
#  调试包没有 R8，所以这个问题只在正式包里现形。
# ─────────────────────────────────────────────────────────────────────────

# 插件的模型类：Gson 反射读写，一个字段都不能少。
-keep class com.dexterous.flutterlocalnotifications.models.** { *; }

# 插件其余的类（两个广播接收器在清单里被点名，会被保留；这里再兜一层，
# 免得以后插件新增的反射类又被删掉）。
-keep class com.dexterous.flutterlocalnotifications.** { *; }

# Gson 自己：TypeToken 的匿名子类是反射建出来的，压缩器同样看不见。
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keepattributes Signature
-keepattributes *Annotation*
-keepclassmembers,allowobfuscation class * {
    @com.google.gson.annotations.SerializedName <fields>;
}
-dontwarn com.google.gson.**
