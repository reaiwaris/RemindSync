/// 首页 / 编辑器 / 卡片上的英文词条。
///
/// 和 `settings_en.dart` 分开维护：按页面拆文件，翻译时不用在一个巨表里翻。
/// key 仍然是中文原文；缺词条时 `tr()` 会回退到中文。
const Map<String, String> uiEn = {
  '仪表盘': 'Dashboard',
  '最近删除': 'Recently deleted',
  'tab.today': 'Today',
  'tab.lists': 'Tasks',
  'tab.calendar': 'Calendar',
  'tab.add': 'Add',
  // 时间与日期
  '逾期': 'Overdue',
  '逾期 · {clock}': 'Overdue · {clock}',
  '今天': 'Today',
  '明天': 'Tomorrow',
  '昨天': 'Yesterday',
  '{hm} 完成': 'done {hm}',
  '昨天 {hm} 完成': 'done yesterday {hm}',
  '明天 {hm}': 'tomorrow {hm}',
  '昨天 {hm}': 'yesterday {hm}',
  '{month}月{day}日 {hm} 完成': 'done {month}/{day} {hm}',
  '{month}月{day}日 {hm}{range}': '{month}/{day} {hm}{range}',
  '全天': 'All day',
  '时间': 'When',
  // 字段
  '标题': 'Title',
  '请输入标题': 'Add a title',
  '备注': 'Notes',
  '输入备注内容': 'Add notes',
  '提醒': 'Reminders',
  '重复': 'Repeat',
  '优先级': 'Priority',
  '标签': 'Tags',
  '添加标签': 'Add a tag',
  '添加': 'Add',
  '自定义': 'Custom',
  '分钟前': 'min before',
  '高': 'High',
  '中': 'Medium',
  '低': 'Low',
  '无': 'None',
  '不': 'None',
  '不重复': 'Never',
  '每天': 'Daily',
  '每周': 'Weekly',
  '每月': 'Monthly',
  '每年': 'Yearly',
  '周一至周五': 'Weekdays',
  '未命名任务': 'Untitled task',
  '已稍后 {n} 分钟': 'Snoozed for {n} min',
  '没能安排稍后提醒，请再试一次': 'Could not schedule the snooze — please try again',
  '新建任务': 'New task',
  '清单详情': 'Task details',
  // 按钮与动作
  '保存': 'Save',
  '取消': 'Cancel',
  '删除': 'Delete',
  '删除任务': 'Delete task',
  '编辑': 'Edit',
  '撤回': 'Undo',
  '删除后无法恢复。': 'This cannot be undone.',
  '删除重复任务': 'Delete a repeating task',
  '只删这一次，还是把这串重复全部删掉？': 'Delete only this time, or the whole repeating series?',
  '只删这次': 'Only this time',
  // 空状态与提示
  '今天没有待办': 'Nothing due today',
  '轻触右下角的加号添一条，提醒会准时响。': 'Tap + to add one — the reminder will fire on time.',
  '最近七天还没有完成的任务': 'Nothing finished in the last seven days',
  '请输入': 'Type here',
  '请输入您的描述快捷添加': 'Describe it and press enter',
  // 同步状态
  '同步状态': 'Sync status',
  '正在同步…': 'Syncing…',
  '已同步 · {clock}': 'Synced · {clock}',
  '未同步': 'Not synced',
  '每 8 分钟自动检查': 'Checks every 8 minutes',
  '还没有同步过': 'Never synced',
  '上次同步没成功': 'The last sync failed',
  '同步还没准备好，稍后再试': 'Sync is not ready yet — try again shortly',
  '同步设置读取失败': 'Could not read the sync settings',
  '先在同步里填好网盘和同步密钥': 'Fill in the drive and sync key first',
  '还没设置网盘，先去设置里填上': 'No drive configured — set it up in Settings',
  '还没填同步密钥，去设置里填上才能读网盘上的数据':
      'No sync key yet — fill it in Settings to read the drive',
  '已填（还没解锁）': 'Set (not unlocked)',
  '已解锁 · {fingerprint}': 'Unlocked · {fingerprint}',
  '同步失败：{text}': 'Sync failed: {text}',
  '网盘临时限制访问（请求太频繁），已暂停 5 分钟，之后会自动重试':
      'The drive is rate limiting us; paused for 5 minutes, then it retries automatically',
  '连接失败: {error}': 'Connection failed: {error}',
  '提醒没排上：{error}': 'Could not schedule the reminder: {error}',
  '没有通知权限，这条任务的提醒不会响':
      'Without notification permission this reminder will not sound',
  '申请通知权限失败: {error}': 'Could not request notification permission: {error}',
  '系统没开「精确闹钟」，提醒可能晚几分钟：设置 → 通知里可以开启':
      'Exact alarms are off, so reminders may drift: enable them in Settings → Notifications',
  '本地数据库打不开，这次没有历史任务':
      'The local database could not be opened, so history is missing this time',
  // 工具提示与计数
  '最该处理': 'Most urgent',
  '接下来': 'Up next',
  '近期完成': 'Finished recently',
  '这台设备': 'This device',
  '本机 {local} 个 · 网盘 {remote} 个': '{local} here · {remote} on the drive',
  '{total} 条 · 本机 {mine} 条': '{total} ops · {mine} written here',
  '{task} 已删除': '{task} deleted',
  '{task} 已标记完成': '{task} completed',
  '{task} 已改回未完成': '{task} marked as not done',
  // 默认清单名（老数据里带过来，翻译一下更好看）
  '收件箱': 'Inbox',
  '个人': 'Personal',
  '工作': 'Work',
  '订阅': 'Subscriptions',
  '上手': 'Getting started',
  '全部': 'All',
  // 日历 / 清单页 / 最近完成
  '上个月': 'Previous month',
  '下个月': 'Next month',
  '今': 'T',
  '今日': 'Today',
  '{year}年{month}月': '{month}/{year}',
  '{month}月{day}日': '{month}/{day}',
  '{count} 项': '{count} items',
  '这天没有安排': 'Nothing on this day',
  '轻触右下角的加号，给这天添一条。': 'Tap + to add something on this day.',
  '这里还没有任务': 'No tasks here yet',
  '换个清单看看，或者轻触右下角的加号添一条。': 'Try another filter, or tap + to add one.',
  '请输入搜索内容': 'Search',
  '搜索结果': 'Results',
  '搜索': 'Search',
  '历史搜索': 'Recent searches',
  '已完成的排在后面': 'Done tasks come last',
  '新建「{title}」': 'Create “{title}”',
  '清空': 'Clear',
  '这个标签下还没有任务': 'Nothing under this tag yet',
  '无标签': 'No tag',
  '最近七天完成的任务': 'Finished in the last seven days',
  '这七天还没有完成的任务': 'Nothing finished in these seven days',
  '做完一件事，它就会出现在这里。': 'Finish something and it lands here.',
  '查看详情': 'Details',
  '改为未完成': 'Mark as not done',
  // 引导 / 首启 / 局域网 / 最近删除 / 新手引导
  '试试左滑编辑、右滑完成这条任务': 'Swipe left to edit, swipe right to complete this task',
  '{prefix}（全天）': '{prefix} · all day',
  '{month}月{day}日 {clock}': '{month}/{day} · {clock}',
  '正在准备第一份清单…': 'Preparing your first list…',
  '已经等了 {seconds} 秒，屏幕上没反应': 'Waited {seconds}s and the screen has not moved',
  '已添加 {n} 条': 'Added {n}',
  '共享目录还没有同步密钥：先成功同步一次网盘':
      'The shared folder has no sync key yet — sync to the drive successfully first',
  '共享服务没起来：{msg}': 'The sharing service did not start: {msg}',
  '配对局域网设备': 'Pair a local device',
  '在对方设备的「同步」设置里看它的 IP 和 6 位配对码，填在下面。':
      'Find its IP and 6-digit pairing code under Sync on the other device, then fill them in below.',
  '对方 IP（可带端口）': 'Other device IP (port optional)',
  '6 位配对码': '6-digit pairing code',
  '配对': 'Pair',
  '配对失败': 'Pairing failed',
  '已配对「{name}」': 'Paired “{name}”',
  '未开启': 'Off',
  '还没有配对设备': 'No paired devices yet',
  '已配对：{names}': 'Paired: {names}',
  '配对码 {code} · {peers}': 'Code {code} · {peers}',
  '本次同步：局域网（{name}）': 'This sync: local network ({name})',
  '本次同步：网盘': 'This sync: drive',
  '未激活 · 同步不可用，可在 设置 → 许可证 里激活':
      'Not activated · sync unavailable; activate in Settings → License',
  '局域网同步失败，已改用网盘：{msg}':
      'Local-network sync failed, switched to the drive: {msg}',
  '还没有许可证 · 同步未启用。\n\n激活后可用：多设备同步、强提醒、外观自定义。':
      'No licence yet · sync is off.\n\nActivation unlocks multi-device sync, strong reminders and custom appearance.',
  '知道了': 'Got it',
  '提醒没排上：检查系统的通知/精确闹钟权限':
      'The reminder could not be scheduled: check notification and exact-alarm permissions',
  '最近删除是空的': 'Recently deleted is empty',
  '点一天看那天的安排': 'Tap a day to see its schedule',
  '搜索“{tag}”或输入关键字': 'Search “{tag}” or type a keyword',
  '搜索“{tag}”，或搜逾期、今天、已完成': 'Search “{tag}”, or overdue, today, done',
  '还没有该关键词的任务': 'No tasks match that keyword',
  '找到 {n} 条': '{n} found',
  '可以搜这些': 'Try searching for',
  '换个词试试，或者搜「逾期」「今天」。': 'Try another word, or “Overdue” / “Today”.',
  '轻触右下角的加号添加一条。': 'Tap + at the bottom right to add one.',
  '提醒：{label}': 'Reminder: {label}',
  '重复：{repeat}': 'Repeat: {repeat}',
  '新手引导': 'Getting started',
  '跳过': 'Skip',
  '下一步': 'Next',
  '即将清除': 'Expires soon',
  '还剩 {n} 小时': '{n}h left',
  '还剩 {n} 分钟': '{n} min left',
  '{title} 已恢复': '{title} restored',
  '删掉的任务和清单留一天，随时可以要回来':
      'Deleted tasks and lists stay for a day — restore them any time',
  '删掉的任务和清单会在这里留一天。': 'Deleted tasks and lists stay here for a day.',
  '恢复': 'Restore',
  '查看': 'View',
  '超过一天会自动清除，不留占用空间。': 'Anything older than a day is removed automatically.',
  '清空最近删除？': 'Empty Recently deleted?',
  '这 {n} 条会被彻底删除，无法恢复。': 'These {n} items will be permanently deleted.',
  // 新手引导（六页）：标题 + 每页三条具体操作说明
  '离线优先的待办，数据在你自己手里': 'An offline-first to-do list that stays in your hands',
  '所有任务先存在这台设备上：没有网络也能新建、勾选和查看。':
      'Every task is stored on this device first: add, tick and browse with no connection.',
  '不需要登录或注册，应用不会把你的清单传到任何服务器。':
      'No sign-up or login, and the app never uploads your lists to a server.',
  '桌面小组件和锁屏强提醒都读这份本地数据，只有这一份。':
      'The home-screen widget and lock-screen reminders all read this one local copy.',
  '一句话就能加任务': 'Add a task in one sentence',
  '点底部「+」，直接写「明天下午三点提醒我交方案」。':
      'Tap + at the bottom and type “remind me to send the proposal tomorrow at 3pm”.',
  '时间和标题会被自动拆开，到点前按你设的提前量提醒。':
      'The time and title are split automatically, and it reminds you by your chosen lead time.',
  '写完按回车就进清单，不用再逐项填时间。':
      'Press enter and it lands in the list — no need to fill in each field.',
  '今天没做完的，会一直留在「逾期」': 'What you miss today stays in Overdue',
  '「今日」只放今天到期的任务，做完会自动划掉。':
      'Today only shows what is due today; finishing a task ticks it off.',
  '过了截止时间还没完成，任务会进「逾期」，不会自己消失。':
      'Once the due time passes, an open task moves to Overdue instead of disappearing.',
  '逾期任务一直排在最前面，直到你完成它或改一个时间。':
      'Overdue tasks stay pinned to the top until you finish them or pick a new time.',
  '复制一段文字，切回来就能变成任务': 'Copy some text, switch back, get a task',
  '在微信、浏览器里复制一段带时间的文字，然后切回应用。':
      'Copy a line with a time on it in WeChat or a browser, then switch back to the app.',
  '应用会弹一张识别卡，确认后直接加入清单；识别错了可以先改。':
      'A draft card pops up: confirm it to add the task, or edit it first if the parse was off.',
  '需要开启无障碍权限：设置 → 权限 → 无障碍服务。':
      'This needs the accessibility service: Settings → Permissions → Accessibility.',
  '同步到你自己的网盘，本地加密后才上传': 'Sync to your own drive — encrypted here before upload',
  '在「设置 → 同步」里填 WebDAV 地址、账号和应用密码。':
      'Fill in the WebDAV address, account and app password under Settings → Sync.',
  '数据先在本机加密，网盘上只有一份看不懂的密文。':
      'Data is encrypted on this device first, so the drive only holds unreadable ciphertext.',
  '换手机时用 12 词恢复码接回同一份数据；同一 Wi-Fi 下优先直连。':
      'On a new phone, use the 12-word recovery code to reconnect; on the same Wi-Fi it tries a direct link first.',
  '把权限开齐，提醒才不会被系统掐掉':
      'Allow the permissions so the system cannot silence reminders',
  '通知权限决定提醒能不能弹出来；Android 12+ 还要允许精确闹钟。':
      'Notification access decides whether a reminder can appear; Android 12+ also needs exact alarms.',
  '忽略电池优化后，后台同步和提醒才不会被系统冻结。':
      'Ignoring battery optimisation keeps background sync and reminders from being frozen.',
  '「设置 → 权限」一页就能逐项检查，缺哪项点哪项去开启。':
      'The Settings → Permissions page lists them all — tap any missing one to enable it.',
  // 最后一页：权限面板
  '下面每一项点一下，就跳到系统设置里对应的那一档。':
      'Tap any row and it jumps straight to that setting in system settings.',
  '开得越全，提醒越准，也越不容易被系统悄悄拦下。':
      'The more you allow, the more accurate reminders get — and the less the system quietly blocks them.',
  '已放开 {granted} / {total} 项': '{granted} of {total} allowed',
  '还有 {n} 项没开。点一下就能跳到系统设置里放开，提醒会更准。':
      '{n} still off. Tap one to open it in system settings — reminders get more accurate.',
  '都开好了，提醒会按你设的时间准点响。': 'All set — reminders will sound right on time.',
  '没能读取系统权限状态': 'Could not read the system permission state',
  '不影响任务的增删改；稍后在「设置 → 权限」里再核对一次。':
      'Adding and editing tasks still works; check again later under Settings → Permissions.',
  '无障碍服务和通知分类不在这里：它们管的是「识别」和「铃声」，不影响提醒准不准。':
      'The accessibility service and the notification categories are not listed here: they cover “recognition” and “sound”, not reminder accuracy.',
  '在「通知」页里找到「锁屏通知」并打开':
      'Open “Lockscreen notifications” on the Notifications page',
  '任务到点的铃声、锁屏通知、重要度都在这一页里改':
      'Task reminder sound, lockscreen notifications and importance — all changed on that page',
  '全屏亮屏提醒的铃声、锁屏通知、重要度都在这一页里改':
      'Strong reminder sound, lockscreen notifications and importance — all changed on that page',
  '开始使用': 'Start using it',
  '第 {n} 页，共 {total} 页': 'Step {n} of {total}',
  // 文件夹（原来的「清单」）
  '文件夹': 'Folders',
  '新建文件夹': 'New folder',
  '编辑文件夹': 'Edit folder',
  '文件夹名称': 'Folder name',
  '图标': 'Icon',
  '选择图标': 'Choose icon',
  '自动识别': 'Auto',
  '换一个': 'Pick another',
  '重命名': 'Rename',
  '删除文件夹': 'Delete folder',
  '默认文件夹': 'Default',
  '已经有同名文件夹': 'A folder with that name already exists',
  '删除文件夹「{name}」？里面的任务会显示在默认文件夹，之后可在「最近删除」恢复。':
      'Delete the folder “{name}”? Its tasks will show in the default folder; you can restore the folder from Recently deleted.',
  '建议文件夹：{name}': 'Suggested folder: {name}',
  '推荐': 'Recommended',
  '选择文件夹': 'Choose folder',
  '逾期 {n}': 'Overdue {n}',
  '点开文件夹看里面的任务': 'Tap a folder to see its tasks',
  '全部收起': 'Collapse all',
  '桌面小组件': 'Home screen widget',
  '调好背景和磨砂，桌面上的组件会立刻重画':
      'Set the background and frost; home screen widgets redraw immediately',
  '跟随主题': 'Match theme',
  '磨砂': 'Frosted',
  '磨砂程度': 'Frost amount',
  '数值越大，卡片越透，桌面壁纸的纹理越明显':
      'Higher values make cards more transparent, showing more of the wallpaper',
  '仅「磨砂」背景可用': 'Available only with the frosted background',
  '显示优先级色条': 'Show priority bar',
  '添加小组件': 'Add a widget',
  '长按桌面空白处 → 小组件 → RemindSync，可选 1×4、2×2、4×2。':
      'Long-press the home screen → Widgets → RemindSync. Sizes: 1×4, 2×2, 4×2.',
  '背景、磨砂与显示项': 'Background, frost and display options',
  '跟随主题时，小组件和系统的浅色 / 深色一起变':
      'With the system theme, the widget follows light / dark',
  '删掉的任务留一天，随时可以要回来': 'Deleted tasks stay here for a day, ready to restore.',
  '删掉的任务会在这里留一天。': 'Deleted tasks stay here for a day.',
  '长按桌面空白处 → 小组件 → RemindSync，可选 1×4、2×2、4×2、4×4。':
      'Long-press the home screen → Widgets → RemindSync. Sizes: 1×4, 2×2, 4×2, 4×4.',
  '锁屏清单': 'Lock-screen list',
  '点亮锁屏时，把接下来最多五条待办一起列出来':
      'When the screen lights up, show up to five upcoming tasks together',
  '窗口里最多五条；同一条只提示一次，上滑收起、点一下进应用':
      'Up to five tasks in the window; each task is shown once; swipe up to hide, tap to open the app',
  '打开后点任务卡任意位置也能完成；左边完成框仍然保留':
      'Tap anywhere on the card to complete it too; the left completion box stays available.',
  '顶部': 'Top',
  '居中': 'Center',
  '底部': 'Bottom',
  '模拟显示': 'Preview',
  '位置': 'Position',
  '按当前背景、磨砂和优先级设置画出来；数据来自你现在的待办':
      'Preview with the current background, frost and priority settings; data comes from your current tasks',
  '顶部、居中或靠近屏幕底部': 'Top, center, or near the bottom of the screen',
  '锁屏卡片可以单独选底色，不会影响桌面小组件':
      'Choose the lock-screen card background separately from home-screen widgets',
  '最多五条；同一条只提示一次。若看不到，请确认已允许显示在其他应用上层、后台运行和自启动。':
      'Up to five items; each is shown once. If it does not appear, check that display over other apps, background running and auto-start are allowed.',
  '数值越大，卡片底色越不透明，透出的壁纸越少':
      'Higher values make the card background more opaque, revealing less wallpaper',
  '所有待办': 'All tasks',
  '提前量内': 'Within lead time',
  '显示范围': 'Show range',
  '「所有待办」显示接下来五条；「提前量内」只看快进入提醒窗口的':
      '“All tasks” shows the next five; “Within lead time” only shows tasks about to enter the reminder window',
  '背景、磨砂、锁屏清单与模拟显示': 'Background, frost, lock-screen list and preview',
  '只影响 2×2、4×2、4×4；1×4 保持原来的样式':
      'Affects 2×2, 4×2 and 4×4 only; 1×4 keeps its original look',
  '锁屏通知卡片的圆角，单独生效':
      'Corner radius of the lock-screen notification card, set separately',
  '最多五条，显示在锁屏通知里；若看不到，请允许通知并在系统设置里开启锁屏通知。':
      'Up to five items, shown in a lock-screen notification. If it is not visible, allow notifications and enable lock-screen notifications in system settings.',
  '背景、圆角、锁屏清单与模拟显示': 'Background, radius, lock-screen list and preview',
  '调好背景、圆角和锁屏清单，预览会立刻更新':
      'Adjust background, radius and the lock-screen list; the preview updates live',
  '按当前背景、圆角、磨砂和优先级设置画出来；数据来自你现在的待办':
      'Preview with the current background, radius, frost and priority settings; data comes from your current tasks',
  '通知权限未开启，锁屏清单不会出现':
      'Notifications are not allowed, so the lock-screen list will not appear',
  '最近逾期': 'Recent overdue',
  '今天还剩': 'Left today',
  '正在设置 {size} 小组件': 'Setting up the {size} widget',
  '1×4 保持原来的圆角，不受这里影响':
      'The 1×4 keeps its original corner radius; this setting does not affect it',
  '常驻显示最近逾期 2 条和今天剩余待办；关闭此开关才会收起':
      'Always show the 2 most recent overdue items and today’s remaining tasks; only turning this switch off hides them',
  '需要允许显示在其他应用上层，否则锁屏清单不会出现':
      'Allow displaying over other apps, otherwise the lock-screen list will not appear',
  '浮层在锁屏上的位置；它不会拦截锁屏触摸':
      'Position of the overlay on the lock screen; it does not block lock-screen touches',
  '常驻显示最近逾期 2 条和今天剩余待办，最多五条；需要允许「显示在其他应用上层」。只有关闭这个开关才会收起。':
      'Always shows the 2 most recent overdue items and today’s remaining tasks, up to 5; allow “Display over other apps”. Only turning this switch off hides it.',
  '锁屏卡片的圆角，单独生效': 'Corner radius of the lock-screen card, applied separately',
  '点击完成框完成': 'Tap the box to complete',
  '打开后卡片左侧显示完成框，点完成框才算完成；关闭时只显示颜色条':
      'When on, a completion box appears on the left; only tapping the box completes the task. When off, the color bar is shown instead.',
  '高低位置': 'Vertical position',
  '0 最靠上，100 最靠下；浮层不拦截锁屏触摸':
      '0 is highest, 100 is lowest; the overlay does not block lock-screen touches',
  '背景透明度': 'Background opacity',
  '0 完全透明，100 完全不透明；磨砂本身带半透明':
      '0 is fully transparent, 100 fully opaque; glass is translucent by design',
  '拖到合适的大小，预览会同步更新':
      'Drag to the size you like; the preview updates as you drag',
  '长按桌面空白处 → 小组件 → RemindSync，可选 1×4、4×2、4×4。':
      'Long-press the home screen → Widgets → RemindSync. Sizes: 1×4, 4×2, 4×4.',
  '锁屏仍不显示时，请在系统设置 → 应用 → RemindSync 中允许「锁屏显示」「后台弹出界面」「自启动」，并关闭电池优化。':
      'If the lock-screen list still does not appear, allow “Show on lock screen”, “Display pop-ups in background” and “Autostart” for RemindSync in System settings → Apps, and turn off battery optimization.',
  '系统设置': 'System settings',
  '调好背景、圆角和小组件尺寸，预览会立刻更新':
      'Adjust the background, corners and widget size; the preview updates immediately',
  '背景、圆角、小组件与模拟显示': 'Background, corners, widgets and previews',
  '4×2 可调 8–24px；1×4 保持原来的圆角':
      '4×2 is adjustable from 8–24 px; 1×4 keeps its original corners',
  '长按桌面空白处 → 小组件 → RemindSync，可选 1×4、4×2。':
      'Long-press the home screen → Widgets → RemindSync. Sizes: 1×4 and 4×2.',
  '悬浮快捷按钮': 'Floating quick button',
  '手机边缘常驻：点一下看今天和逾期，拖动后吸附左右边缘；底部 1/8 不能放。':
      'Stays on the screen edge: tap for today and overdue, drag to snap left or right; the bottom 1/8 is off limits.',
  '需要允许显示在其他应用上层，否则快捷按钮不会出现':
      'Allow display over other apps, or the quick button will not appear',
  '去允许': 'Allow',
  '在弹窗里向右滑动任务可以完成，不能编辑。':
      'Swipe a task to the right in the popup to complete it; editing is not available here.',
  '最该关注': 'Focus now',
  '今日剩余': 'Rest of today',
  '无清单': 'No tasks',
  '按钮优先级配色': 'Button priority color',
  '开启后按钮背景显示「最该关注」里离现在最快任务的优先级颜色；没有可关注任务时保持黑色。':
      'When on, the button background uses the priority color of the soonest task in Focus now; it stays black when there is no such task.',
  '手机边缘常驻：点一下看今天、最该关注和今日剩余，拖动后吸附左右边缘；拖到底部 1/8 可关闭。':
      'Lives at the screen edge: tap for Today, Focus now and Rest of today; drag and it snaps to the left/right edge; drag into the bottom 1/8 to close.',
  '今天没有安排': 'Nothing planned today',
  '手机边缘常驻：点一下看逾期和接下来，拖动后吸附左右边缘；拖到底部 1/8 可关闭。':
      'Lives at the screen edge: tap for Overdue and Next; drag and it snaps to the left/right edge; drag into the bottom 1/8 to close.',
  '开启后按钮背景显示「接下来」中未来两小时里离现在最快任务的优先级颜色；没有时保持黑色。':
      'When on, the button background uses the priority color of the soonest task due within the next two hours; it stays black when there is none.',
  '像素': 'Pixel',
  '便签自动伸出提醒': 'Auto-expand note reminder',
  '开启后，任务到期前 10 分钟便签自动伸出，显示任务标题和时间，90 秒后缩回；关闭后不再伸出。':
      'When on, the note expands 10 minutes before a task is due, showing its title and time, then retracts after 90 seconds; off disables it.',
  '打开应用时自动隐藏，应用内直接查看。':
      'Hidden while RemindSync is open; view everything inside the app.',
  '时间范围': 'Time range',
  '开始': 'Start',
  '截止': 'End',
  '设截止': 'Set end',
  '选截止日期': 'Select end date',
  '选截止时间': 'Select end time',
  '日期': 'Date',
  'AI 正在识别细节…': 'AI is recognizing details…',
};
