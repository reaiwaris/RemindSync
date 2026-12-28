/// 英文词条：key 就是中文原文。
///
/// 为什么用中文当 key：这堆文案本来就是中文写的，用原文当 key 不需要另造一套
/// 命名，翻译者也能直接看到上下文；缺词条时自动回退中文，界面不会出现空白。
final Map<String, String> settingsEn = {
  // 设置页卡片标题用的短 key（历史原因保留），英文也要有。
  'app.name': 'RemindSync',
  'settings.title': 'Settings',
  'settings.sync': 'Sync',
  'settings.theme': 'Theme',
  'settings.language': 'Language',
  'settings.notifications': 'Notifications',
  'settings.appearance': 'Appearance',
  'settings.selfcheck': 'Sync check-up',
  'settings.backup': 'Backup & restore',
  'settings.about': 'About',
  'settings.language.system': 'Follow system',

  '设置': 'Settings',
  '返回': 'Back',
  '保存': 'Save',
  '取消': 'Cancel',
  '关闭': 'Close',
  '完成': 'Done',
  '复制': 'Copy',
  '导入': 'Import',
  '生成': 'Generate',
  '重置': 'Reset',
  '清空': 'Clear',
  '今天 {hm}': 'Today {hm}',
  '明天 {hm}': 'Tomorrow {hm}',
  '{month}月{day}日 {hm}': '{month}/{day} {hm}',
  '{year}年{month}月{day}日 周{weekday}': '{year}-{month}-{day} {weekday}',
  '{count} 条': '{count} scheduled',
  '{_selfCheck.where((step) => step.ok).length}/{_selfChecklength} 项正常':
      '{_selfCheck.where((step) => step.ok).length}/{_selfChecklength} OK',
  '高': 'High',
  '中': 'Medium',
  '低': 'Low',
  '无': 'None',
  '悬浮': 'Floating',
  '通栏': 'Full width',
  '浅色': 'Light',
  '深色': 'Dark',
  '跟随系统': 'Follow system',
  '简体中文': '简体中文',
  '任务总数': 'Total tasks',
  '逾期数量': 'Overdue',
  '待完成': 'Open',
  '已创建': 'Created',
  '已填写': 'Filled in',
  '未填写': 'Not set',
  '已保存': 'Saved',
  '保存设备名': 'Save device name',
  '设备名称': 'Device name',
  '这台设备的名字': 'This device’s name',
  '只是给人看的标签：同步记录里会写上是哪台设备改的，方便回头查。':
      'A label for humans: sync records show which device made each change.',
  '安全': 'Security',
  '危险操作': 'Danger zone',
  '使用手册': 'User guide',
  '隐私说明': 'Privacy',
  '免责声明与授权': 'Terms & license',
  '这一页讲清三件事：代码怎么授权、你的数据归谁、出问题谁负责。':
      'Three things: how the code is licensed, where your data lives, and who '
          'is responsible when something goes wrong.',
  '网盘由你自己提供：用境内服务器和域名时，ICP 备案等合规义务需自行完成。':
      'The drive is yours: if it runs on a mainland-China server and domain, '
          'the ICP filing and other compliance duties are yours to complete.',
  '关于': 'About',
  '我的数据': 'My data',
  '版本': 'Version',
  '检查更新': 'Check for updates',
  '正在检查更新…': 'Checking for updates…',
  '已是最新版本（当前 {version}）': 'You’re up to date (current {version})',
  '检查失败，请稍后重试': 'Check failed — please try again later',
  '连不上更新服务器，检查一下网络再试':
      'Can’t reach the update server — check your connection and try again',
  '更新服务器没响应（超时），稍后再试':
      'The update server didn’t respond in time — try again later',
  '更新服务器返回 {code}，稍后再试': 'The update server returned {code} — try again later',
  '更新服务器返回的内容看不懂，稍后再试':
      'The update server sent something unreadable — try again later',
  '发现新版本': 'Update available',
  '当前 {current} → 最新 {latest}': 'Current {current} → Latest {latest}',
  '打开下载页': 'Open download page',
  '稍后': 'Later',
  '立即更新': 'Update now',
  '正在下载 {percent}%': 'Downloading {percent}%',
  '下载完成后会打开系统安装界面。': 'The system installer opens when the download finishes.',
  '这个版本没有应用内安装包，会用浏览器打开下载页。':
      'This release has no in-app installer — the download page opens in your browser.',
  '已取消下载': 'Download cancelled',
  '下载失败': 'Download failed',
  '下载超时，网络不太稳定。可以打开下载页用浏览器下载。':
      'The download timed out — the network looks unstable. Open the download page to get it in a browser instead.',
  '下载失败，请检查网络后重试；也可以打开下载页用浏览器下载。':
      'Download failed. Check your connection and try again, or open the download page to get it in a browser.',
  '保存安装包失败，请检查存储空间后重试；也可以打开下载页用浏览器下载。':
      'Couldn’t save the installer. Check free storage and try again, or open the download page to get it in a browser.',
  '服务器暂时没有返回安装包，请稍后重试；也可以打开下载页用浏览器下载。':
      'The server didn’t return the installer. Try again later, or open the download page to get it in a browser.',
  '下载到的安装包是空的，请稍后重试；也可以打开下载页用浏览器下载。':
      'The downloaded installer is empty. Try again later, or open the download page to get it in a browser.',
  '请允许「安装未知应用」，返回后会自动继续安装':
      'Allow “Install unknown apps”, then come back — installation will continue automatically.',
  '无法启动安装': 'Couldn’t start the installer',
  '安装包已经下载好，但系统没能打开安装界面。可以打开下载页用浏览器重新下载。':
      'The installer is downloaded, but the system couldn’t open its install screen. Open the download page to get it in a browser instead.',
  '没能打开浏览器，请手动访问 {url}':
      'Couldn’t open a browser. Please visit {url} manually.',
  '另有 {n} 条会一起添加': 'Plus {n} more will be added',
  '已添加 {n} 条': 'Added {n}',
  '加密提醒 · 同步到自己的网盘': 'Encrypted reminders · synced to your own drive',
  '任务保存在这台设备本地，同步时用自己的网盘账号传一份加密文件；没有服务器替你保管任何东西。':
      'Tasks live on this device. Syncing uploads one encrypted file to your own drive — no server holds anything for you.',
  '同步': 'Sync',
  '同步密钥': 'Sync key',
  '同步目录': 'Sync folder',
  '同步目录（留空 = 自动找 remindsync）': 'Sync folder (blank = find remindsync)',
  '同步密钥（电脑上的 12 个单词，或当初设的密码）':
      'Sync key (the 12 words from the desktop, or the passphrase you chose)',
  '同步密钥已复制': 'Sync key copied',
  '同步设置已重置': 'Sync settings reset',
  '服务器地址': 'Server URL',
  '账号': 'Account',
  '应用密码': 'App password',
  '账号与密码': 'Account and password',
  '账号或应用密码还没填': 'Account or app password is missing',
  '还没填地址': 'No server URL yet',
  '地址要以 http:// 或 https:// 开头': 'The URL must start with http:// or https://',
  '留空：先找 remindsync，再找地址本身':
      'Leave blank: try remindsync first, then the URL itself',
  '测试连接': 'Test connection',
  '立即同步': 'Sync now',
  '连接网盘': 'Connect',
  '重置同步设置': 'Reset sync settings',
  '重置同步设置？': 'Reset sync settings?',
  '清掉网盘地址、账号与设备名，不动任务':
      'Clears the drive URL, account and device name. Tasks are untouched.',
  '网盘地址、账号、应用密码和设备名都会清空，任务本身不受影响。':
      'The drive URL, account, app password and device name will be cleared. Your tasks stay.',
  '已填同步密钥，同步的文件可以被解开。': 'A sync key is set, so synced files can be decrypted.',
  '没填同步密钥时同步只能同步普通任务': 'Without a sync key only plain tasks can sync',
  '没填同步密钥时，只有普通任务会同步；要和另一台设备互相同步，得填它的 12 个词或主口令。':
      'Without a sync key only plain tasks sync; to share with another device, enter its 12 words or passphrase.',
  '填另一台设备上的 12 个词或主口令；两台设备填一样的，任务就能互相同步。':
      'Enter the 12 words or passphrase from another device. The same key on both sides means tasks sync.',
  '同步密钥（另一台设备上的 12 个词，或你当初设置的主口令）':
      'Sync key (the 12 words from another device, or the passphrase you chose)',
  '重新生成 12 词': 'Regenerate 12 words',
  '生成 12 词': 'Generate 12 words',
  '生成 12 词、设置主口令': 'Generate 12 words, set a passphrase',
  '正在读设备…': 'Reading devices…',
  '网盘上还没有同步数据：先在「网盘设置」里配好网盘并同步一次，这里才能生成 12 词。':
      'No sync data on the drive yet: set up the drive under “Drive settings” and sync once — then you can generate the 12 words here.',
  '第一次使用不需要生成——填好网盘信息、设置一个主口令，第一次同步时会自动创建。创建后这里会出现 12 词恢复码。':
      'No need to generate on first use — fill in the drive details and set a passphrase; the first sync creates it. The 12-word recovery code appears here afterwards.',
  '先解锁再操作：先在同步页成功同步一次':
      'Unlock first: complete one successful sync on the sync page',
  '网盘上还没有密钥文件：第一次同步会自动创建，不需要手动生成。':
      'There is no key file on the drive yet: the first sync creates it, so no manual generation is needed.',
  '显示': 'Show',
  '隐藏': 'Hide',
  '已复制': 'Copied',
  '生成新的同步密钥？': 'Generate a new sync key?',
  '新的同步密钥': 'New sync key',
  '旧的 12 个单词会立刻作废，另一台设备要换成新词才能继续同步。\n任务本身不会动。':
      'The old 12 words stop working immediately; the other device must switch to the new ones. Tasks are untouched.',
  '生成一把新的：旧的 12 个词立刻作废，另一台设备要换成新的。主密钥不变，已经同步过的任务不用重传。':
      'Creates a new one; the old 12 words stop working and the other device must switch. The master key is unchanged, so nothing is re-uploaded.',
  '把这 12 个词填到另一台设备的「同步密钥」里，两边就能互相同步。':
      'Enter these 12 words in the other device’s “sync key” field to link both sides.',
  '抄下来或者复制走；关掉这个窗口之后，这台设备也不会再显示它。':
      'Write them down or copy them. This device will not show them again after you close this.',
  '正在生成…': 'Generating…',
  '正在重建…': 'Rebuilding…',
  '数据同步状态': 'Sync status',
  '从列表里删除': 'Remove from list',
  '从设备列表里删除？': 'Remove this device from the list?',
  '只会删掉「{name}」在网盘上的那条在场记录，它下次同步时还会重新出现。这不是吊销：那台设备手上的钥匙仍然有效。真要让它不能再同步，请用上面的「生成 12 词」换一把新钥匙。':
      'This only deletes the presence record for “{name}” on the drive; it will show up again the next time that device syncs. It is not a revocation — the key on that device still works. To stop it from syncing, use “Generate 12 words” above to switch to a new key.',
  '同步失败': 'Sync failed',
  '确定': 'OK',
  '重建网盘密钥文件': 'Rebuild the sync key file',
  '重建网盘上的密钥文件？': 'Rebuild the key file on the drive?',
  '会生成一把新钥匙并覆盖网盘上现有的密钥文件：本机任务不丢、会整份重传，其它设备原来的 12 词立刻作废。':
      'This creates a new key and overwrites the key file on the drive. Tasks on this phone are kept and uploaded again; the old twelve words stop working on every other device.',
  '重建': 'Rebuild',
  '重建失败': 'Rebuild failed',
  '给新密钥设一个主口令': 'Set a passphrase for the new key',
  '至少 8 位，自己记得住就行。它和下面生成的 12 词都能打开同一份数据。':
      'At least 8 characters, just something you will remember. It and the twelve words below open the same data.',
  '两次输入不一致': 'The two entries do not match',
  '网盘上的密钥文件已被别的设备换掉、本机这把钥匙打不开它时才用。':
      'Use this only when another device has replaced the key file on the drive and this device\'s key no longer opens it.',
  '已重建 · {clock}': 'Rebuilt · {clock}',
  '已重建，但任务还没上传：{msg}': 'Rebuilt, but tasks are not uploaded yet: {msg}',
  '没能生成：{error}': 'Could not generate: {error}',
  '同步密钥只保存在这台设备上（跟任务数据库放在同一个应用私有目录里），不会写进同步文件，也不会发到任何地方。':
      'The sync key stays on this device (in the app’s private folder next to the task database). It is never uploaded.',
  '同步自检': 'Sync check-up',
  '开始检查': 'Run check',
  '检查中…': 'Checking…',
  '还没检查过。点下面的按钮跑一遍。': 'Not checked yet. Tap the button below.',
  '自检没能跑完：{error}': 'Check-up did not finish: {error}',
  '已排程的提醒': 'Scheduled reminders',
  '系统里排上的提醒': 'Reminders in the system',
  '现在没有需要提醒的任务': 'No tasks need a reminder right now',
  '有 {pending} 条等着响': '{pending} waiting to fire',
  '有 {expected} 条任务该响，系统里只排上 {pending} 条：到点不会响':
      '{expected} tasks should fire but only {pending} are scheduled: they will not sound',
  '接下来会响的提醒': 'Upcoming reminders',
  '通知': 'Notifications',
  '通知权限': 'Notification permission',
  '精确闹钟': 'Exact alarms',
  '去允许通知': 'Allow notifications',
  '去允许精确闹钟': 'Allow exact alarms',
  '允许全屏提醒': 'Allow full-screen reminders',
  '允许悬浮窗（强提醒直接弹出）': 'Allow overlay (strong reminders pop up directly)',
  '已允许全屏提醒': 'Full-screen reminders allowed',
  '打开系统通知设置': 'Open system notification settings',
  '已允许，提醒能响': 'Allowed — reminders will sound',
  '未允许，提醒不会响': 'Not allowed — reminders will not sound',
  '已允许，提醒会准点到达': 'Allowed — reminders arrive on time',
  '未允许，提醒会有几分钟的浮动': 'Not allowed — reminders can drift by minutes',
  '没有拿到全屏通知权限，强提醒会退化成普通提醒':
      'Without full-screen permission, strong reminders fall back to plain ones',
  '测试普通通知': 'Test notification',
  '测试强提醒': 'Test strong reminder',
  '通知已发送，看看通知栏': 'Notification sent — check the shade',
  '这个平台不能发通知': 'Notifications are unavailable on this platform',
  '这个平台没有系统通知设置': 'No system notification settings on this platform',
  '后台运行（国产系统必做）': 'Background operation (required on some Chinese ROMs)',
  '在系统设置里允许「提醒同步」发送通知，并关闭对它的电池优化。':
      'Allow notifications for RemindSync in system settings and turn off battery optimisation for it.',
  '在权限管理里打开「自启动」与「后台运行」，避免清理后台时被一并结束。':
      'Enable autostart and background running in permission manager so it survives cleanup.',
  '在最近任务界面把本应用下拉锁定，防止一键清理时被清掉。':
      'Lock this app in the recents screen so “clear all” does not kill it.',
  '如果手机支持「精确闹钟」，请在系统设置中把该权限设为允许。':
      'If the phone supports exact alarms, allow that permission in system settings.',
  '被系统强制结束后，重新打开一次应用即可恢复提醒排期。':
      'After a force stop, open the app once to restore reminder scheduling.',
  '提醒由系统通知承载。下面这几项权限决定了「到点能不能真的响」。':
      'Reminders ride on system notifications. These permissions decide whether they actually sound.',
  '外观': 'Appearance',
  '主题': 'Theme',
  '语言': 'Language',
  '底部栏样式': 'Bottom bar style',
  '圆角 {_radius.toStringAsFixed(0)}':
      'Corner radius {_radius.toStringAsFixed(0)}',
  '恢复默认圆角': 'Reset corner radius',
  '恢复默认颜色': 'Reset colours',
  '动画效果': 'Animations',
  '信息密度': 'Density',
  '震动反馈': 'Haptic feedback',
  '每周从哪天开始': 'Week starts on',
  '优先级颜色': 'Priority colours',
  '备份与恢复': 'Backup & restore',
  '导出备份': 'Export backup',
  '导入备份': 'Import backup',
  '粘贴备份内容': 'Paste backup',
  '把导出的 JSON 粘贴到这里': 'Paste the exported JSON here',
  '导出的是一份 JSON，复制到剪贴板里就能存到任何地方；导入时把它粘贴回来。任务本身保存在这台设备本地，同步到网盘的是另一份加密文件。':
      'The export is JSON you can paste anywhere; import it back the same way. Tasks stay on this phone; syncing uploads a separate encrypted file.',
  '已导入 {count} 条任务': 'Imported {count} tasks',
  '导入失败：{errormessage}': 'Import failed: {errormessage}',
  '已复制到剪贴板': 'Copied to clipboard',
  '格式看起来没问题': 'Looks well-formed',
  '已允许': 'Allowed',
  '未允许': 'Not allowed',
  '（强提醒）': ' (strong)',
  '这台设备上的全部任务都会被删掉，撤不回来。同步到网盘的那份不受影响。':
      'Every task on this device will be deleted; this cannot be undone. The copy on your drive is untouched.',
  '删除这台设备上的全部任务，不能撤销': 'Delete all tasks on this device. Cannot be undone.',
  '清空本机任务': 'Clear tasks on this device',
  '清空本机任务？': 'Clear tasks on this device?',
  '已清空本机任务': 'Cleared tasks on this device',
  // 第一台设备：空网盘上的「创建」与「连接」
  '网盘里还没有同步数据': 'No sync data on the drive yet',
  '这台设备可以作为第一台：创建一个同步密钥，之后别的设备用这 12 个词加入。':
      'This device can be the first one: create a sync key, then other devices join with those 12 words.',
  '创建同步密钥': 'Create sync key',
  '正在创建…': 'Creating…',
  '输入口令（至少 8 位）→ 创建 → 弹出 12 个词':
      'Enter a passphrase (8+ characters) → create → the 12 words appear',
  '已经有别的设备在用了？': 'Already using another device?',
  '填那台设备的 12 个词或主口令，再点「连接」。':
      'Enter that device’s 12 words or passphrase, then tap Connect.',
  '连接': 'Connect',
  '正在检查网盘上有没有同步数据…': 'Checking the drive for sync data…',
  '这台设备现在就能当第一台：点「创建同步密钥」；或者填另一台设备的 12 个词再点「连接」。':
      'This device can be the first one: tap “Create sync key”, or enter the 12 words from another device and tap Connect.',
  '设一个口令（至少 8 个字符）。它和稍后显示的 12 个词都能打开这份数据。':
      'Choose a passphrase (at least 8 characters). It and the 12 words shown next both open this data.',
  '会在 {path}/vault.bin 里创建第一份。':
      'The first copy will be created at {path}/vault.bin.',
  '两次输入的口令不一致': 'The two passphrases do not match',
  '口令': 'Passphrase',
  '创建': 'Create',
  '同步密钥已创建': 'Sync key created',
  '已上传，另一台设备用这 12 个词即可加入。':
      'Uploaded. Another device can join with these 12 words.',
  '网盘里已经有数据了，不能覆盖：请用另一台设备的 12 词来解锁。':
      'The drive already holds data, so nothing was overwritten: unlock it with the other device’s 12 words.',
  '这个地址不允许访问（403），确认它是 WebDAV 根路径':
      'This address is not allowed (403); make sure it is the WebDAV root path.',
  '网盘上还没有同步数据：到「同步」卡片里点「创建同步密钥」，这台设备就能当第一台；创建之后这里才会出现「重新生成 12 词」。':
      'No sync data on the drive yet: tap “Create sync key” in the sync card to make this device the first one. “Regenerate 12 words” appears here afterwards.',
  '网盘上还没有密钥文件：在「同步」里点「创建同步密钥」建第一份。':
      'No key file on the drive yet: tap “Create sync key” in the sync card to make the first one.',
  // 许可证与激活码
  '许可证': 'License',
  '已激活': 'Activated',
  '已激活 · {id}': 'Activated · {id}',
  '试用中 · 还剩 {n} 天': 'Trial · {n} days left',
  '未激活 · 试用已结束': 'Not activated · trial ended',
  '状态': 'Status',
  '许可证 ID': 'License ID',
  '签发日期': 'Issued',
  '最多设备数': 'Max devices',
  '更换激活码': 'Change activation code',
  '换机器时把新码输进来即可': 'Enter a new code when you switch machines',
  '输入激活码': 'Enter activation code',
  '粘贴激活码（RSYNC1.…）': 'Paste the code (RSYNC1.…)',
  '激活': 'Activate',
  '激活中…': 'Activating…',
  '激活后可用': 'Available after activation',
  '激活后': 'After activation',
  '还没有激活码？': 'No code yet?',
  '扫码购买激活码 · 购买后把激活码粘贴到下面的「输入激活码」里':
      'Scan to buy a code · paste it into “Enter activation code” below afterwards',
  '购买二维码没能加载出来。可以到爱发电搜索「RemindSync」购买激活码。':
      'The purchase QR code could not load. Search for “RemindSync” on Afdian to buy a code.',
  '激活成功，强提醒与同步已解锁': 'Activated — strong reminders and sync are unlocked',
  '激活失败，请稍后再试；多次失败请把激活码发给客服核对。':
      'Activation failed — try again shortly. If it keeps failing, send the code to support to check.',
  '本机数据仍在，激活后自动恢复同步。':
      'Your data is still here; syncing resumes as soon as you activate.',
  '试用期内全功能可用。到期后外观自定义、强提醒、多设备同步会停用，本地待办与提醒照常。':
      'Everything works during the trial. When it ends, custom appearance, strong reminders and multi-device sync stop; local tasks and reminders keep working.',
  '已停用：外观自定义（颜色 / 圆角 / 底部栏 / 背景）、强提醒、多设备同步。':
      'Disabled: custom appearance (colours / radius / bottom bar / background), strong reminders, multi-device sync.',
  '仍可用：本地待办、提醒、日历、搜索、备份。':
      'Still available: local tasks, reminders, calendar, search, backup.',
  '输入激活码即可恢复；原来的外观与强提醒设置会自动回来，数据没有丢。':
      'Enter a code to restore it; your appearance and strong-reminder settings come back automatically and no data is lost.',
  '激活码格式不正确，请检查后重试':
      'That activation code is malformed — check it and try again',
  '该激活码版本不受支持，请升级软件或联系客服':
      'This code’s version is not supported — update the app or contact support',
  '该激活码不适用于本软件': 'This code does not belong to RemindSync',
  '激活码内容损坏，请联系客服': 'The code’s contents are damaged — contact support',
  '激活码无效或已被篡改': 'The code is invalid or has been tampered with',
  '订单号对不上：请填购买时的爱发电订单号后 6 位':
      'Order number mismatch — enter the last 6 characters of your Afdian order number',
  '有': 'Yes',
  // 许可证独立页（状态卡 / 功能对比 / 购买说明）+ 首页悬浮按钮
  '试用中': 'Trial',
  '还剩 {n} 天': '{n} days left',
  '本地待办照常，其余暂时收起': 'Local tasks keep working, the rest is on hold',
  '永久全功能可用：同步、强提醒、外观自定义都已解锁。':
      'Everything is unlocked for good: sync, strong reminders and custom appearance.',
  '一次付费，永久使用；不联网也能用': 'Pay once, use it forever — works offline too',
  '功能对比': 'What you get',
  '购买说明': 'Before you buy',
  '一次付费，永久使用，没有订阅、没有续费。':
      'One payment, yours forever — no subscription, no renewal.',
  '离线验签：激活码在本机验签，不联网、不上传任何信息。':
      'Verified offline: your code is checked on this device — nothing is uploaded.',
  '数据归你：任务存在本机，同步走你自己的网盘。':
      'Your data is yours: tasks stay on this device, sync runs through your own cloud drive.',
  '查看许可证': 'View license',
  '不再提示购买许可证': 'Stop reminding me to buy a license',
  '本地待办 · 提醒 · 日历 · 小部件': 'Tasks · reminders · calendar · widgets',
  '导出 JSON / ICS': 'Export JSON / ICS',
  '多设备同步（WebDAV 加密）': 'Multi-device sync (encrypted WebDAV)',
  '强提醒（到点全屏）': 'Strong reminders (full screen)',
  '外观自定义（颜色 · 底部栏样式）': 'Custom appearance (colours · bottom bar)',
  // 许可证页：银行卡样式的卡片 + 权限页的「后台弹出界面」
  '已激活的许可证': 'Activated license',
  '未激活的许可证': 'Not activated yet',
  '保存中…': 'Saving…',
  '下载图片': 'Download image',
  '已保存到相册': 'Saved to your photos',
  '已保存，请在看图程序里另存': 'Saved — save a copy from the image viewer',
  '这台设备上暂时存不了': 'Can’t save on this device right now',
  '保存失败，请稍后再试': 'Couldn’t save. Try again in a moment.',
  '后台弹出界面': 'Background pop-ups',
  '应用能盖在别的应用上面（系统里叫「显示在其他应用上层」）':
      'The app can be drawn over other apps (called “Display over other apps” in system settings)',
  '应用切到后台时还能不能弹窗；小米 / OPPO 等 ROM 在「应用权限管理」里单独一档，和「悬浮窗」不是一回事':
      'Whether the app can still pop up in the background; Xiaomi / OPPO ROMs give this its own entry under “App permissions”, separate from “Display over other apps”',
  '在「应用权限管理」里找到「后台弹出界面」并打开':
      'Turn on “Background pop-ups” under App permissions',
  // 背景调整页
  '调整背景': 'Adjust background',
  '缩放': 'Zoom',
  '模糊': 'Blur',
  '拖动移动，双指缩放；模糊越大，卡片越像毛玻璃':
      'Drag to move, pinch to zoom; the more blur, the more the cards look like frosted glass',
  // 设置页其余卡片
  '重新观看引导': 'Replay the tour',
  '再看一遍': 'Watch again',
  '保留一天': 'Kept for a day',
  // 「及时同步」开关已经删掉：检查永远开着，节奏固定 8 分钟。
  '每 8 分钟自动检查一次网盘索引（前台、后台和锁屏都查，关不掉）':
      'Checks the drive index every 8 minutes (foreground, background and locked — this cannot be turned off)',
  '索引没变就只发这一个请求；变了才跑一轮完整同步。':
      'If the index is unchanged, that single request is all it sends; only a change starts a full sync.',
  // 权限页
  '权限': 'Permissions',
  '点一行去系统设置里开启': 'Tap a row to open the system setting',
  '这些权限全部放开，后台同步与提醒才最稳。':
      'With all of these allowed, background sync and reminders are at their most reliable.',
  '这些是「提醒到点会不会响、后台会不会被冻结」的开关。点一行就能去系统设置里改，回来这里会重新读一次。':
      'These decide whether reminders actually sound and whether the system freezes background work. Tap a row to change it in system settings; this page re-reads the state when you come back.',
  '正在读取系统权限…': 'Reading system permissions…',
  '全屏通知': 'Full-screen notifications',
  // 权限分组与新增的特殊权限：名字要和系统设置里那一项对得上，
  // 用户在设置里看到「后台弹出界面」，这里也得是同一个说法。
  '提醒与响铃': 'Reminders & alerts',
  '后台运行': 'Background running',
  '识别与辅助': 'Recognition & help',
  '发送全屏通知': 'Send full-screen notifications',
  '锁屏显示': 'Show on the lock screen',
  '锁屏上能看见提醒内容（系统里叫「锁屏通知」）':
      'So reminder content is visible on the lock screen (called “Lock screen notifications” in system settings)',
  '悬浮窗（后台弹出界面）': 'Overlay (background pop-ups)',
  '应用切到后台时仍能弹出提醒窗口':
      'So reminder windows can still pop up while the app is in the background',
  '悬浮窗': 'Overlay',
  '忽略电池优化': 'Ignore battery optimisation',
  '完全后台行为': 'Unrestricted background',
  '后台锁定': 'Lock in recents',
  '无障碍服务': 'Accessibility service',
  '自启动（部分国产 ROM）': 'Autostart (some Chinese ROMs)',
  '提醒才能在到点时弹出': 'So reminders pop up when they are due',
  '提醒才能准点（Android 12+）': 'So reminders fire on time (Android 12+)',
  '允许全屏提醒：锁屏上才能全屏弹出强提醒（Android 14+）':
      'Allow full-screen alerts: strong reminders can take over the lock screen (Android 14+)',
  '锁屏上才能全屏弹出强提醒（Android 14+）':
      'So strong reminders can take over the lock screen (Android 14+)',
  '应用切到后台时仍能弹出提醒':
      'So reminders still pop up while the app is in the background',
  '系统才不会把后台同步冻结': 'So the system does not freeze background sync',
  '应用 → 电池 → 无限制；部分 ROM 才有这一档，查不到就手动确认':
      'Apps → Battery → Unrestricted; only some ROMs have this step, otherwise check it yourself',
  '在任务列表里下拉这张卡片，点「锁定」': 'Pull the card down in the task list and tap “Lock”',
  '在任务列表里下拉这张卡片，点「锁定」；各 ROM 手势不同，查不到':
      'Pull the card down in the task list and tap “Lock”; the gesture differs per ROM and cannot be read',
  '用于读取你复制的文字，自动提取成任务；不会上传，不读取其它应用的输入框。':
      'Reads the text you copy and turns it into tasks. Nothing is uploaded, and input fields in other apps are never read.',
  '关闭后将无法自动识别复制内容。':
      'Once it is off, copied text can no longer be recognised automatically.',
  '开启后，在别的应用里复制文字就会自动识别。':
      'Turn it on and text you copy in other apps is recognised automatically.',
  '去开启': 'Turn on',
  '去关闭': 'Turn off',
  '在系统设置 → 应用 → 自启动里打开；开机后能自动运行':
      'Turn it on in Settings → Apps → Autostart; the app then starts after a reboot',
  '在「系统设置 → 应用 → 自启动」里打开': 'Turn it on in “Settings → Apps → Autostart”',
  '没能打开系统设置，请到「系统设置 → 应用 → 提醒同步」里手动开启':
      'Could not open system settings — enable it manually in “Settings → Apps → RemindSync”',
  '需手动确认': 'Check manually',
  '已开启': 'On',
  // 识别来源
  '识别来源': 'Where text is recognised',
  '复制后自动识别': 'Recognise after copying',
  '从粘贴板快速添加': 'Quick add from the clipboard',
  '根据用户复制来添加': 'Add from what you copy',
  '测试通知': 'Send a test notification',
  '优先局域网': 'Prefer local network',
  '同一 Wi-Fi 下先走局域网，连不上或密钥不一致时自动回退网盘。':
      'On the same Wi-Fi it tries the local network first and falls back to the drive if it cannot connect or the keys differ.',
  '配对局域网设备…': 'Pair a local device…',
  '悬浮窗：不用打开应用也能加清单': 'Floating window: add tasks without opening the app',
  '开会': 'Meeting',
  '悬浮栏圆角 {r}': 'Floating bar radius {r}',
  '导出的是一份 JSON，复制到剪贴板里就能存到任何地方；导入时把它粘贴回来。任务本身保存在手机本地，同步到网盘的是另一份加密文件。':
      'The export is JSON — copy it anywhere and paste it back to import. Tasks stay on this phone; the drive receives a separate encrypted file.',
  '设置没保存成功，请再试一次': 'Settings were not saved — try again',
  '没能生成，请再试一次': 'Generation failed — try again',
  '普通': 'Free',
  '已排好的提醒': 'Scheduled reminders',
  '还没有排上的提醒。给任务设一个时间，它就会出现在这里。':
      'No reminders scheduled yet. Give a task a time and it will show up here.',
  '准时': 'On time',
  '今天 {time}': 'Today {time}',
  '明天 {time}': 'Tomorrow {time}',
  '{m}月{d}日 {time}': '{m}/{d} {time}',
  '没能读取这张照片，换一张试试': 'Could not read that photo — try another',
  '设置背景': 'Set background',
  '已设置': 'Set',
  '选一张照片当作背景；卡片和页面会变成毛玻璃，透出这张图。':
      'Pick a photo as the background; cards and pages turn into frosted glass with it showing through.',
  '换一张': 'Choose another',
  '从相册选择': 'Choose from gallery',
  '调整位置': 'Adjust position',
  '背景模糊 {v}': 'Background blur {v}',
  '小卡片不透明度 {v}%': 'Small card opacity {v}%',
  '越小越透：30% 已经能看清背后的照片，90% 只透一点。':
      'Lower is more transparent: at 30% the photo shows through clearly, at 90% only slightly.',
  '大卡片不透明度 {v}%': 'Large card opacity {v}%',
  '大卡片指弹窗、底部栏、快速添加；50% 以下字会看不清，所以不到更低。':
      'Large cards are dialogs, the bottom bar and quick add; below 50% text becomes hard to read, so it stops there.',
  '移除背景': 'Remove background',

  // —— 设置页分组标题（5 组） ——
  '数据与同步': 'Data & sync',
  '外观与语言': 'Look & language',
  '提醒与权限': 'Reminders & permissions',
  '备份与账户': 'Backup & account',
  '其它': 'Other',

  // —— 权限入口与权限页的读取失败状态 ——
  '通知、闹钟、后台等': 'Notifications, alarms, background',
  '无法读取': 'Unavailable',
  '无法读取系统权限状态': 'Could not read permission status',
  '读取系统权限时出错了；不影响任务的增删改和提醒的其它功能。':
      'Reading the system permissions failed. Adding and editing tasks still works.',
  '重试': 'Retry',

  // —— 许可证卡片（代码绘制的那张卡）与功能对比表 ——
  '一次买断': 'One-time purchase',
  '永久使用': 'use forever',
  '全部功能已解锁': 'Everything is unlocked',
  '同步 · 强提醒 · 外观自定义': 'Sync · strong reminders · custom appearance',
  '爱发电': 'Afdian',
  '·扫码支持': '·Scan to support',
  '普通\\激活': 'Free\\Activated',
  '待办·提醒·日历·小部件': 'Tasks · reminders · calendar · widgets',
  '多设备同步（自填WebDAV）': 'Multi-device sync (bring your own WebDAV)',
  '外观自定义（后续持续更新）': 'Custom appearance (more coming later)',
  '后续更新的功能': 'Features added in later updates',

  // —— 外观独立页 ——
  '一处调好，整个应用跟着变': 'Set it once, the whole app follows',
  // 三大区：外观 / 提醒 / 系统
  '提醒': 'Reminders',
  '系统': 'System',
  '外观自定义': 'Appearance',
  '这些是你每天都会看见的东西：底栏、背景、圆角、颜色。':
      'What you look at every day: the bottom bar, the background, corners, colours.',
  '提醒响起来的样子，以及锁屏上那张常驻的待办卡片。':
      'How reminders announce themselves, and the todo card that lives on your lock screen.',
  '和日期有关的全局习惯。': 'Global habits around dates.',
  '底栏': 'Bottom bar',
  '背景': 'Background',
  '界面': 'Interface',
  '颜色': 'Colours',
  '日历': 'Calendar',
  '底栏、背景、颜色': 'Bottom bar, background, colours',
  '样式': 'Style',
  '悬浮时底栏是一颗浮起来的胶囊，能透出下面的内容':
      'The floating bottom bar sits above the content like a capsule',
  '悬浮栏圆角': 'Floating bar radius',
  '圆角': 'Corner radius',
  '卡片、弹窗、列表的圆角大小': 'Corner rounding of cards, dialogs and lists',
  '紧凑模式一行能塞下更多内容': 'Compact mode fits more on one line',
  '页面切换、卡片浮起时的那点动效': 'The little animations on page changes and card lifts',
  '按钮、下拉、滑动这些操作要不要震一下': 'Whether taps, pulls and swipes buzz',
  '清单和日历按哪一天算一周的开头': 'Which day starts the week in lists and calendar',
  '恢复默认': 'Reset to default',
  // —— 强提醒的震动节奏 ——
  '震动节奏': 'Vibration pattern',
  '强提醒响的时候按这一档震；应用里和锁屏上是同一套':
      'The pattern a strong reminder vibrates in — the same one in the app and on the lock screen',
  '渐强': 'Escalating',
  '心跳': 'Heartbeat',
  '急促': 'Rapid',
  '闹钟': 'Alarm',
  '由弱到强三段递进，最容易把人叫醒':
      'Three stages from soft to loud — the one that wakes people up',
  '一重一轻两下，像心跳一下一下地敲': 'One strong beat and one soft, tapping like a heartbeat',
  '密集的短脉冲，马达弱的机型也听得见': 'Dense short pulses, noticeable even with a weak motor',
  '两下一组、一组比一组响，像闹钟一样':
      'Two pulses per group, each group louder — like an alarm',
  '试听': 'Preview',
  // —— 锁屏上的待办卡片（锁屏小组件）——
  '锁屏待办': 'Lock screen todos',
  '锁屏常驻': 'Keep on the lock screen',
  '到点前这段时间，锁屏上显示接下来要做的待办':
      'During that lead time the lock screen shows the todos coming up',
  '有新安排进入提前量时，点亮屏幕提示一次':
      'When new todos enter the lead window, one reminder appears as you turn the screen on',
  '到点前这段时间，锁屏上一直挂着接下来要做的待办':
      'During that lead time the lock screen keeps the upcoming todos in view',
  '提前多久显示': 'How far ahead',
  '到点前这么久，卡片开始显示这一条':
      'The card starts showing this todo this long before it is due',
  '到点前这么久，卡片就挂上锁屏': 'The card goes up this long before a todo is due',
  '窗口里最多显示两条；没有待办时卡片空着': 'At most two todos; with none, the card stays empty',
  '窗口里最多两条；同一条只提示一次，上滑收起、点一下进应用':
      'At most two todos; each one is shown once — swipe up to dismiss, tap to open the app',
  '提示出现时，锁屏时钟会临时让位一次，上滑就回去。':
      'While the reminder is up, the lock-screen clock steps aside for a moment; swipe up and it comes back.',
  '窗口里最多显示两条；没有待办就不显示，左右一划可以先收起来':
      'At most two todos in view; nothing is shown when there is none, and you can swipe it away for now',
  '怎么放到锁屏上': 'How to put it on the lock screen',
  '锁屏界面 → 长按空白处 → 添加小组件 → 选 RemindSync。只需要加一次，之后卡片自己跟着待办更新。':
      'Lock screen → long-press empty space → Add widget → pick RemindSync. You only add it once; after that the card follows your todos by itself.',
  '需要 Android 14 及以上，并且系统支持锁屏小组件。':
      'Needs Android 14 or later, and a system that supports lock-screen widgets.',
  '要让它出现在锁屏上，还需要': 'For it to appear on the lock screen you also need',
  '显示在其他应用上层': 'Display over other apps',
  '去授权': 'Allow',
  '在系统设置里允许「后台运行 / 自启动」，否则锁屏上不会出现':
      'Allow “run in background / auto-start” in the system settings, otherwise it will not appear',
  '它会在通知栏留一条「正在运行」——那是系统对常驻服务的要求，不是卡片本身。':
      'It leaves a “running” entry in the notification shade — that is the system requiring a background service, not the card itself.',
  '卡片底色': 'Card background',
  '跟随应用时，锁屏上的卡片和桌面上的卡片是同一档深浅':
      'When it follows the app, the lock-screen card is exactly as light or dark as the cards in the app',
  '跟随应用': 'Follow the app',
  '无背景': 'No background',
  '毛玻璃': 'Frosted glass',
  '还没设置网盘，点这里去填': 'No drive set up yet — tap to fill it in',
  '上次同步没成功，点这里看原因': 'The last sync did not go through — tap to see why',
  '已同步': 'Synced',
  // —— 同步页（网盘信息 / 问题 / 折叠的网盘设置）——
  '版本 {v}': 'Version {v}',
  '上次同步': 'Last sync',
  '上次检查': 'Last check',
  '还没检查过': 'Not checked yet',
  '最近遇到的问题': 'Recent problems',
  '这段时间没遇到问题': 'Nothing went wrong lately',
  '还没配置网盘，先填下面的地址与账号':
      'No drive set up yet — fill in the address and account below',
  '地址、账号、应用密码、同步目录与设备名称':
      'Address, account, app password, folder and device name',
  '第一次使用：先填这里': 'First time: fill this in', // —— 同步 / 关于两页 ——
  '网盘、同步密钥与设备': 'Drive, sync key and devices',
  '版本、设备与授权说明': 'Version, devices and licence notes',
  '网盘信息': 'Drive details',
  '设备': 'Device',
  '网盘设置': 'Drive settings',
  '应用信息': 'App info',
  '网盘上的数据': 'Data on the drive',
  '自动（remindsync）': 'Automatic (remindsync)',
  '未设置': 'Not set up',
  '还没有': 'Not yet',
  // —— 同步诊断：远端记录拉不下来时把数字说出来 ——
  '远端索引里 {total} 条，其中 {missing} 条取不到文件、{bad} 条解不开{sample}':
      '{total} entries in the remote index: {missing} had no file, '
          '{bad} would not open{sample}',
  '（第一条：{e}）': ' (first: {e})',
  // —— 限流时的提示 ——
  'HTTP {code}（网盘限流；已拉 {got}/{total} 条，稍后接着来）':
      'HTTP {code} (the drive is rate-limiting; {got}/{total} pulled, will resume later)',
  // —— 整体主题 / 点击卡片完成 ——
  '主题样式': 'Theme style',
  '换一套整体样式：底色、卡片、字体、描边和圆角一起变':
      'Change the whole look: page, cards, type, borders and corners together',
  '默认': 'Default',
  '复古': 'Retro',
  '纸张': 'Paper',
  '简洁': 'Minimal',
  '点击卡片完成': 'Tap a card to complete',
  '打开后点一下任务卡就能完成；关闭时只能用左右滑动':
      'When on, tapping a task card completes it; when off, only swiping does',
  '强提醒震动频率': 'Strong reminder vibration pattern',
  '像素': 'Pixel', '更多功能': 'More features',
  '小组件、悬浮快捷按钮与模拟显示': 'Widgets, floating quick button and previews',
  '小组件、悬浮按钮与模拟显示': 'Widgets, floating quick button and previews',
  '普通通知、强提醒、默认提前量': 'Normal notifications, strong reminders, default lead',
  '普通通知': 'Normal notifications',
  '强提醒通知': 'Strong reminder notifications',
  '默认提醒': 'Default reminder',
  '新任务默认提前多久提醒；预装为 5 分钟，可以随时调整。':
      'How early new tasks remind by default; preset to 5 minutes and adjustable anytime.',
  '提醒种类': 'Reminder types',
  '勾选提醒时可以选择这些提前量；点“添加”可以继续追加自定义时间。':
      'These offsets appear when choosing a reminder; tap Add to create more custom times.',
  '数量': 'Amount',
  '分钟': 'Minutes',
  '小时': 'Hours',
  '天': 'Days',
  '周': 'Weeks',
  '月': 'Months',
  '请输入大于 0 的提醒时间': 'Enter a reminder time greater than 0',
  '提醒时间太长了': 'That reminder time is too long',
  '这个提醒已经有了': 'That reminder already exists',
  '已导出日历文件': 'Calendar file exported',
  '无法保存文件，已复制日历内容': 'Could not save the file; calendar content copied',
  '请选择 .ics 日历文件': 'Choose an .ics calendar file',
  '已导入 {count} 条日历事件': 'Imported {count} calendar events',
  '导出 .ics': 'Export .ics',
  '导入 .ics': 'Import .ics',
  '支持飞书、钉钉、iCloud、Google 日历等标准 .ics 日历文件。':
      'Works with standard .ics calendars such as Feishu, DingTalk, iCloud and Google Calendar.',
  '兼容飞书、钉钉、iCloud、Google 日历等 .ics（RFC 5545）文件。':
      'Works with standard .ics (RFC 5545) files from Feishu, DingTalk, iCloud, Google Calendar and more.',
  'RemindSync 完整备份（JSON）': 'RemindSync full backup (JSON)',
  'JSON 只用于本应用的全量备份；导出的日历事件请优先使用上面的 .ics。':
      'JSON is only for a full RemindSync backup; prefer the .ics buttons above for calendar events.',
  '日历文件是空的': 'The calendar file is empty',
  '不是有效的 .ics 日历文件': 'This is not a valid .ics calendar file',
  '日历文件里没有可导入的事件': 'The calendar file has no events to import',
  '{n} 周前': '{n} weeks before',
  '{n} 个月前': '{n} months before', '选择单位': 'Choose unit',
  '{n} 种': '{n} types',
  '在提醒弹窗里可以添加；这里点开查看并删除自定义项。':
      'Add them in the reminder popup; open here to view and delete custom types.',
  '在提醒弹窗里添加的项可以在这里删除；默认项保留。':
      'Types added in the reminder popup can be deleted here; defaults stay.',
  '自定义提醒': 'Custom reminder',
  '自定义项可以删除；默认项保留。': 'Custom types can be removed; defaults stay.',
  '点开管理；展开“自定义提醒”可以添加，自定义项可删除。':
      'Open to manage; expand “Custom reminder” to add, and delete custom types.',
  '时间轴视图': 'Timeline view',
  '开启后，在日历页长按底部「今」切换到时间轴，再长按切回；默认关闭。':
      'When on, long-press “Today” on the calendar page to switch to timeline; long-press again to return. Off by default.',
  '首页时间轴': 'Home timeline',
  '开启后，长按底部栏左侧清单按钮，把首页切换为时间轴；点击清单按钮回到普通首页。默认关闭。':
      'When on, long-press the leftmost list button in the bottom bar to turn the home page into a timeline; tap the list button to return to the normal home. Off by default.',
  '本周': 'This week',
  '时间轴': 'Timeline',
  '点开管理；在底部填写数量、选择单位后可以直接添加，自定义项可删除。':
      'Open to manage; enter an amount, choose a unit, and add directly from the bottom. Custom types can be deleted.',
};
