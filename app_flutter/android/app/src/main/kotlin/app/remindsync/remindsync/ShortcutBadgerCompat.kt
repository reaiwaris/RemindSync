package app.remindsync.remindsync

import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle

/**
 * 桌面图标角标（ShortcutBadger 那一套，但自己实现，不引第三方库）。
 *
 * 国内 ROM 没有统一的角标 API：每家启动器各有一组私有广播 / ContentProvider。
 * 这里按当前**默认桌面**的包名挑一种写法，写进去就返回 true；认不出桌面或写
 * 失败返回 false——调用方（`TaskBadge`）只记日志、什么都不显示，不会用通知
 * 去凑一个角标。
 *
 * 支持：小米/Redmi/Poco（MIUI/HyperOS）、OPPO/ColorOS/realme/OnePlus、vivo/iQOO、
 * 华为/荣耀、三星、Sony、HTC、ADW、Apex、Nova、华硕。
 *
 * 所有写入都包在 runCatching 里：这些私有接口在不同 ROM 版本上参数会变，
 * 失败只代表「这个桌面不支持」，绝不能让角标把应用弄崩。
 */
object ShortcutBadgerCompat {

    private val miuiPackages = setOf(
        "com.miui.home",
        "com.miui.home.launcher",
    )

    private val oppoPackages = setOf(
        "com.oppo.launcher",
        "com.oppo.launcher2",
        "com.coloros.launcher",
        "com.oplus.launcher",
        "com.oneplus.launcher",
        "com.realme.launcher",
    )

    private val vivoPackages = setOf(
        "com.vivo.launcher",
        "com.vivo.launcher.orange",
        "com.bbk.launcher2",
        "com.iqoo.launcher",
    )

    private val huaweiPackages = setOf(
        "com.huawei.android.launcher",
        "com.hihonor.android.launcher",
        "com.honor.launcher",
    )

    private val samsungPackages = setOf(
        "com.sec.android.app.launcher",
        "com.samsung.android.launcher",
        "com.sec.android.app.twlauncher",
    )

    private val sonyPackages = setOf(
        "com.sonyericsson.home",
        "com.sonyericsson.launcher",
        "com.sonymobile.home",
    )

    private val htcPackages = setOf("com.htc.launcher")

    private val adwPackages = setOf("org.adw.launcher", "org.adwfreak.launcher")

    private val apexPackages = setOf("com.anddoes.launcher")

    private val novaPackages = setOf("com.teslacoilsw.launcher")

    private val asusPackages = setOf(
        "com.asus.launcher",
        "com.asus.launcher.zenui",
    )

    /**
     * 把 [count] 写到当前桌面的角标上。
     *
     * @return true 表示桌面认识我们这一套接口（写完不抛异常）；false 表示这个
     *   桌面不在支持列表里，图标右上角不会出现数字（不会发通知兜底）。
     */
    fun setBadge(context: Context, count: Int): Boolean {
        val launcher = launcherPackage(context) ?: return false
        val action: () -> Boolean = when (launcher) {
            in miuiPackages -> ({ writeMiui(context, count) })
            in oppoPackages -> ({ writeOppo(context, launcher, count) })
            in vivoPackages -> ({ writeVivo(context, count) })
            in huaweiPackages -> ({ writeHuawei(context, count) })
            in samsungPackages -> ({ writeSamsung(context, count) })
            in sonyPackages -> ({ writeSony(context, count) })
            in htcPackages -> ({ writeHtc(context, count) })
            in adwPackages -> ({ writeAdw(context, count) })
            in apexPackages -> ({ writeApex(context, count) })
            in novaPackages -> ({ writeNova(context, count) })
            in asusPackages -> ({ writeAsus(context, count) })
            else -> return false
        }
        return runCatching(action).getOrDefault(false)
    }

    /** 当前默认桌面的包名；查不到时返回 null。 */
    private fun launcherPackage(context: Context): String? {
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        return runCatching {
            context.packageManager
                .queryIntentActivities(intent, 0)
                .firstOrNull { it.activityInfo != null }
                ?.activityInfo
                ?.packageName
        }.getOrNull()
    }

    /** 本应用的启动 Activity 类名；部分接口要 `package/class` 两个字段。 */
    private fun launcherActivity(context: Context): String {
        val intent = Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setPackage(context.packageName)
        return runCatching {
            context.packageManager
                .queryIntentActivities(intent, 0)
                .firstOrNull()
                ?.activityInfo
                ?.name
        }.getOrNull() ?: ""
    }

    /** 小米 / Redmi：`content://com.android.badge/badge`，ContentValues 写 extra + tag。 */
    private fun writeMiui(context: Context, count: Int): Boolean {
        val uri = Uri.parse("content://com.android.badge/badge")
        val values = ContentValues().apply {
            put("extra", count)
            put("tag", context.packageName)
        }
        val inserted = runCatching { context.contentResolver.insert(uri, values) }
            .getOrNull()
        if (inserted != null) return true

        // 老 MIUI 只认 call("setAppBadgeCount")；新版本走 insert。
        val extras = Bundle().apply { putInt("app_badge_count", count) }
        val result = runCatching {
            context.contentResolver.call(uri, "setAppBadgeCount", null, extras)
        }.getOrNull()
        return result != null
    }

    /** OPPO / ColorOS / realme / OnePlus：两套广播都发一遍兼容不同版本。 */
    private fun writeOppo(context: Context, launcher: String, count: Int): Boolean {
        runCatching {
            context.sendBroadcast(
                Intent("com.oppo.unsettledevent").apply {
                    setPackage(launcher)
                    putExtra("pakeageName", context.packageName)
                    putExtra("number", count)
                    putExtra("upgradeNumber", count)
                },
            )
        }
        runCatching {
            context.sendBroadcast(
                Intent("com.oppo.launcher.action.SET_BADGE").apply {
                    setPackage(launcher)
                    putExtra("packageName", context.packageName)
                    putExtra("badge_number", count)
                    putExtra("count", count)
                },
            )
        }
        return true
    }

    /** vivo / iQOO。 */
    private fun writeVivo(context: Context, count: Int): Boolean {
        context.sendBroadcast(
            Intent("com.vivo.notification.request.badge").apply {
                putExtra("package", context.packageName)
                putExtra("class", launcherActivity(context))
                putExtra("count", count)
            },
        )
        return true
    }

    /** 华为 / 荣耀：ContentProvider `change_badge` + 同名广播。 */
    private fun writeHuawei(context: Context, count: Int): Boolean {
        val activity = launcherActivity(context)
        val extras = Bundle().apply {
            putString("package", context.packageName)
            putString("class", activity)
            putInt("badgenumber", count)
        }
        var applied = false
        runCatching {
            context.contentResolver.call(
                Uri.parse("content://com.huawei.android.launcher.settings/badge/"),
                "change_badge",
                null,
                extras,
            )
            applied = true
        }
        for (action in listOf(
            "com.huawei.android.launcher.change_badge",
            "com.hihonor.android.launcher.change_badge",
        )) {
            runCatching {
                context.sendBroadcast(
                    Intent(action).apply {
                        putExtras(extras)
                    },
                )
                applied = true
            }
        }
        return applied
    }

    /** 三星：`content://com.sec.badge/apps`，同一行先 update 再 insert。 */
    private fun writeSamsung(context: Context, count: Int): Boolean {
        val uri = Uri.parse("content://com.sec.badge/apps")
        val activity = launcherActivity(context)
        val values = ContentValues().apply {
            put("package", context.packageName)
            put("class", activity)
            put("badgecount", count)
        }
        runCatching {
            val cursor = context.contentResolver.query(
                uri,
                arrayOf("_id"),
                "package = ?",
                arrayOf(context.packageName),
                null,
            )
            cursor?.use {
                if (it.moveToFirst()) {
                    val id = it.getLong(0)
                    context.contentResolver.update(
                        uri,
                        values,
                        "_id = ?",
                        arrayOf(id.toString()),
                    )
                } else {
                    context.contentResolver.insert(uri, values)
                }
            } ?: context.contentResolver.insert(uri, values)
        }
        // 新三星（OneUI）的接口。
        val extras = Bundle().apply { putInt("app_badge_count", count) }
        runCatching {
            context.contentResolver.call(
                Uri.parse("content://com.samsung.android.badge/badge"),
                "setAppBadgeCount",
                null,
                extras,
            )
        }
        return true
    }

    private fun writeSony(context: Context, count: Int): Boolean {
        context.sendBroadcast(
            Intent("com.sonyericsson.home.action.UPDATE_BADGE").apply {
                putExtra(
                    "com.sonyericsson.home.intent.extra.badge.PACKAGE_NAME",
                    context.packageName,
                )
                putExtra(
                    "com.sonyericsson.home.intent.extra.badge.ACTIVITY_NAME",
                    launcherActivity(context),
                )
                putExtra(
                    "com.sonyericsson.home.intent.extra.badge.SHOW_MESSAGE",
                    count > 0,
                )
                putExtra(
                    "com.sonyericsson.home.intent.extra.badge.MESSAGE",
                    count.toString(),
                )
                putExtra("com.sonyericsson.home.intent.extra.badge.COUNT", count)
            },
        )
        return true
    }

    private fun writeHtc(context: Context, count: Int): Boolean {
        val component = ComponentName(context, launcherActivity(context))
        runCatching {
            context.sendBroadcast(
                Intent("com.htc.launcher.action.SET_NOTIFICATION").apply {
                    putExtra(
                        "com.htc.launcher.extra.COMPONENT",
                        component.flattenToShortString(),
                    )
                    putExtra("com.htc.launcher.extra.COUNT", count)
                },
            )
        }
        runCatching {
            context.sendBroadcast(
                Intent("com.htc.launcher.action.UPDATE_SHORTCUT").apply {
                    putExtra("packagename", context.packageName)
                    putExtra("count", count)
                },
            )
        }
        return true
    }

    private fun writeAdw(context: Context, count: Int): Boolean {
        context.sendBroadcast(
            Intent("org.adw.launcher.counter.SEND").apply {
                putExtra("PNAME", context.packageName)
                putExtra("COUNT", count)
            },
        )
        return true
    }

    private fun writeApex(context: Context, count: Int): Boolean {
        context.sendBroadcast(
            Intent("com.anddoes.launcher.COUNTER_CHANGED").apply {
                putExtra("package", context.packageName)
                putExtra("class", launcherActivity(context))
                putExtra("count", count)
            },
        )
        return true
    }

    private fun writeNova(context: Context, count: Int): Boolean {
        context.sendBroadcast(
            Intent("com.teslacoilsw.launcher.update_badge").apply {
                setPackage("com.teslacoilsw.launcher")
                putExtra("tag", context.packageName)
                putExtra("package", context.packageName)
                putExtra("count", count)
            },
        )
        return true
    }

    private fun writeAsus(context: Context, count: Int): Boolean {
        context.sendBroadcast(
            Intent("com.asus.launcher.action.SET_BADGE").apply {
                putExtra(
                    "com.asus.launcher.extra.SET_BADGE_PACKAGE_NAME",
                    context.packageName,
                )
                putExtra(
                    "com.asus.launcher.extra.SET_BADGE_COUNT",
                    count,
                )
            },
        )
        return true
    }
}
