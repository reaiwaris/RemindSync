/// 「AI 智能录入」相关的词条：采集面板、验收页、设置页。
///
/// 单独一个文件，而不是塞进 `ui_en.dart` / `languages.dart`：
/// 这批词条有明确的生命周期（跟着语音识别 + AI 录入这个功能走），
/// 以后要改口径——比如把「作者没有服务器」这句改得更准确——只动一个文件，
/// 不用在几万行的大表里翻。
///
/// key 仍然是中文原文：简体直接显示原文，繁体走 `toHant()` 逐字转换，
/// 其余语言用这里的译文。合并点在 `app_locale.dart`（运行时）和
/// `test/i18n_coverage_test.dart`（校验）。
library;

const Map<String, String> aiEn = {
  // —— 采集面板 ——
  '智能录入': 'Smart capture',
  '说一段话、拍张照或丢个文件，AI 拆成清单后由你确认。':
      'Say a sentence, snap a photo or drop a file — AI splits it into a list, then you confirm.',
  '正在听…（再点一下结束）': 'Listening… (tap again to stop)',
  '正在听…': 'Listening…',
  '已停止，点这里再说': 'Stopped — tap here to speak again',
  '正在转写…': 'Transcribing…',
  '正在录音，说完点这里': 'Recording — tap here when you are done',
  '系统识别不可用，点这里录音转文字':
      'System recognition is unavailable — tap to record and transcribe',
  '录不了音，检查麦克风权限': 'Cannot record — check the microphone permission',
  '更多方式': 'More ways',
  'AI 识别': 'Read with AI',
  '先说点什么，或者输入一句': 'Type or say something first',
  '这个接口没有语音转写，换一个支持的服务，或装个语音识别引擎':
      'This endpoint has no speech-to-text; use one that has it, or install a speech engine',
  '转写模型不对，检查设置里的「语音转文字模型」':
      'The transcription model was rejected — check “Speech-to-text model” in Settings',
  '填好下面这些，「+」里就能用语音、拍照和文件。':
      'Fill these in and the “+” sheet gains speech, camera and files.',
  '添加': 'Add',
  '没有听清，再说一遍试试': 'Did not catch that — say it again',
  '本机识别，不联网': 'On-device recognition, no network',
  '点一下开始说话': 'Tap to speak',
  '点这里继续说': 'Tap here to keep talking',
  '系统识别不可用': 'System recognition is unavailable',
  '说的话会出现在这里，可以直接改':
      'What you said shows up here — edit it freely',
  '说点什么，会自动识别': 'Say something — it recognizes by itself',
  '照片识别': 'From a photo',
  '拍照识别': 'Take a photo',
  '文件识别': 'From a file',
  '复制链接': 'Paste a link',
  'AI 正在识别…': 'AI is reading…',
  '停下来就会自动识别': 'It recognizes by itself once you stop',
  '重新识别': 'Try again',
  '剪贴板里没有内容': 'The clipboard is empty',
  '正在读取链接…': 'Reading the link…',
  '这不是一个能打开的链接': 'That is not a link that can be opened',
  '打不开这个链接，检查一下网络':
      'Could not open the link — check your network',
  '这个链接打不开': 'That link will not open',
  '这个链接不是网页，读不了正文': 'That link is not a web page, so there is no text to read',
  '这个页面没有可读的文字': 'That page has no readable text',
  '读不了这个链接：{msg}': 'Could not read the link: {msg}',
  'AI 接口还没配置，去设置里填一下':
      'The AI endpoint is not set up yet — fill it in under Settings',
  '内容会直接发给你填的接口，作者没有服务器。':
      'Content goes straight to the endpoint you entered — the author runs no server.',
  '需要麦克风权限': 'Microphone permission needed',
  '语音识别没有成功，请再试一次':
      'Speech recognition did not work, please try again',
  '选图片失败：{msg}': 'Could not pick an image: {msg}',
  '这个文件是空的': 'This file is empty',
  '只支持图片和文本文件': 'Only images and text files are supported',
  '先说点什么，或者选一张图片': 'Say something, or pick an image',
  'AI 接口还没配置': 'The AI endpoint is not set up yet',
  '连不上接口，检查一下网络':
      'Could not reach the endpoint — check your network',
  '接口返回错误，检查密钥和模型名':
      'The endpoint returned an error — check the key and the model name',
  '模型没有返回内容': 'The model returned nothing',
  '返回格式看不懂，再试一次': 'Could not read the reply — try again',
  '没有识别出任务': 'No tasks were found',
  '识别失败：{msg}': 'Recognition failed: {msg}',

  // —— 语音识别的具体报错 ——
  // 「没听清」和「连不上语音服务」是两回事，用户要做的下一步也完全不同。
  // 只回一句「语音识别没有成功」等于什么都没说。
  '这台手机没装语音识别引擎，装上后这里会自动出现录音':
      'This phone has no speech engine installed — once one is added, the recorder appears here',
  '没听清，再说一遍试试': 'Did not catch that — try again',
  '没有听到声音': 'No sound was picked up',
  '语音识别连不上网络，检查一下网络':
      'Speech recognition cannot reach the network — check your connection',
  '系统语音服务暂时不可用': 'The system speech service is unavailable right now',
  '语音识别被系统拒绝了': 'The system refused the speech recognition request',
  '语音识别正忙，稍等一下': 'Speech recognition is busy — give it a moment',
  '识别请求太频繁，稍后再试': 'Too many recognition requests — try again later',
  '这台设备不支持这个语言的语音识别':
      'This device does not support speech recognition for this language',
  '麦克风没有声音': 'The microphone picked up nothing',
  '系统说不准能不能用语音识别':
      'The system cannot tell whether speech recognition works here',

  // —— 验收页 ——
  'AI 识别出 {n} 条': 'AI found {n} items',
  '全选': 'Select all',
  '全不选': 'Clear all',
  '确认后才会加入清单，改错了直接在这里改。':
      'Nothing is added until you confirm — fix anything right here.',
  '确认后才加进清单，改错了直接在这里改':
      'Not added until you confirm — edit it right here',
  '添加 {n} 条': 'Add {n} items',
  '已加入「{title}」': 'Added “{title}”',
  '没有时间': 'No time',
  '到点提醒': 'Right on time',
  '提前 {n} 分钟': '{n} min before',
  '提前 {n} 小时': '{n} h before',
  '提前 {n} 天': '{n} d before',

  // —— 设置页 ——
  'AI 智能录入': 'AI smart capture',
  '添加方式': 'How to add',
  '「+」点开之后走哪条路。手动输入就是一直以来的那张纸。':
      'What the “+” button opens. Manual entry is the same sheet as always.',
  '手动输入': 'Manual entry',
  '启用 AI 智能录入': 'Enable AI smart capture',
  '接口地址': 'Endpoint URL',
  'API 密钥': 'API key',
  '模型': 'Model',
  '看图模型（留空就用上面那个）':
      'Vision model (leave empty to reuse the one above)',
  '语音转文字模型（如 whisper-1）':
      'Speech-to-text model (e.g. whisper-1)',
  '系统语音识别用不了时，录音会发到上面这个接口转成文字。':
      'When system speech recognition cannot be used, the recording goes to this endpoint to be transcribed.',
  '测试中…': 'Testing…',
  '连接正常': 'Connection is fine',
  '测试失败': 'Test failed',
  '内容会直接发到你填的接口，作者没有服务器；密钥只存在这台手机上，不会同步到网盘。':
      'Content goes straight to the endpoint you entered — the author runs no server; the key stays on this phone and is never synced to your drive.',
};

const Map<String, String> aiJa = {
  // —— 采集面板 ——
  '智能录入': 'スマート入力',
  '说一段话、拍张照或丢个文件，AI 拆成清单后由你确认。':
      '話す・撮る・ファイルを渡す。AI がリストに分けてくれるので、確認してから追加します。',
  '正在听…（再点一下结束）': '聞いています…（もう一度タップで終了）',
  '正在听…': '聞いています…',
  '已停止，点这里再说': '停止しました。ここを押すと再開します',
  '正在转写…': '文字に変換中…',
  '正在录音，说完点这里': '録音中。話し終えたらここを押してください',
  '系统识别不可用，点这里录音转文字':
      '端末の音声認識が使えません。ここを押すと録音して文字にします',
  '录不了音，检查麦克风权限': '録音できません。マイクの権限を確認してください',
  '更多方式': 'その他の方法',
  'AI 识别': 'AI で読み取る',
  '先说点什么，或者输入一句': 'まず何か入力するか話してください',
  '这个接口没有语音转写，换一个支持的服务，或装个语音识别引擎':
      'この接続先には音声→文字がありません。対応サービスに変えるか、音声認識エンジンを入れてください',
  '转写模型不对，检查设置里的「语音转文字模型」':
      '文字起こしモデルが拒否されました。設定の「音声→文字モデル」を確認してください',
  '填好下面这些，「+」里就能用语音、拍照和文件。':
      '以下を入力すると、「+」で音声・撮影・ファイルが使えます。',
  '添加': '追加',
  '没有听清，再说一遍试试': 'うまく聞き取れませんでした。もう一度お願いします',
  '本机识别，不联网': '端末内で認識（通信なし）',
  '点一下开始说话': 'タップして話す',
  '点这里继续说': 'ここを押すと続けて話せます',
  '系统识别不可用': '端末の音声認識が使えません',
  '说的话会出现在这里，可以直接改': '話した内容がここに出ます。そのまま編集できます',
  '说点什么，会自动识别': '話しかけると自動で認識します',
  '照片识别': '写真から',
  '拍照识别': '撮影',
  '文件识别': 'ファイルから',
  '复制链接': 'リンク貼付',
  'AI 正在识别…': 'AI が解析中…',
  '停下来就会自动识别': '話したら自動で認識します',
  '重新识别': 'もう一度認識',
  '剪贴板里没有内容': 'クリップボードに内容がありません',
  '正在读取链接…': 'リンクを読み込み中…',
  '这不是一个能打开的链接': '開けるリンクではありません',
  '打不开这个链接，检查一下网络':
      'このリンクを開けません。ネットワークを確認してください',
  '这个链接打不开': 'このリンクは開けません',
  '这个链接不是网页，读不了正文':
      'このリンクはウェブページではないため、本文を読めません',
  '这个页面没有可读的文字': 'このページには読める文字がありません',
  '读不了这个链接：{msg}': 'このリンクを読めません：{msg}',
  'AI 接口还没配置，去设置里填一下':
      'AI の接続先がまだ設定されていません。設定で入力してください',
  '内容会直接发给你填的接口，作者没有服务器。':
      '内容は設定した接続先へ直接送られます。作者のサーバーは介在しません。',
  '需要麦克风权限': 'マイクの権限が必要です',
  '语音识别没有成功，请再试一次': '音声認識に失敗しました。もう一度お試しください',
  '选图片失败：{msg}': '画像を選べませんでした：{msg}',
  '这个文件是空的': 'このファイルは空です',
  '只支持图片和文本文件': '画像とテキストファイルのみ対応です',
  '先说点什么，或者选一张图片': '話すか、画像を選んでください',
  'AI 接口还没配置': 'AI の接続先がまだ設定されていません',
  '连不上接口，检查一下网络': '接続先につながらません。ネットワークを確認してください',
  '接口返回错误，检查密钥和模型名':
      '接続先がエラーを返しました。キーとモデル名を確認してください',
  '模型没有返回内容': 'モデルが何も返しませんでした',
  '返回格式看不懂，再试一次': '応答を解釈できませんでした。もう一度お試しください',
  '没有识别出任务': 'タスクが抽出されませんでした',
  '识别失败：{msg}': '認識に失敗しました：{msg}',

  // —— 语音识别的具体报错 ——
  '这台手机没装语音识别引擎，装上后这里会自动出现录音':
      'この端末には音声認識エンジンが入っていません。入れるとここに録音が現れます',
  '没听清，再说一遍试试': 'うまく聞き取れませんでした。もう一度お試しください',
  '没有听到声音': '音声を拾えませんでした',
  '语音识别连不上网络，检查一下网络':
      '音声認識がネットワークにつながらません。ネットワークを確認してください',
  '系统语音服务暂时不可用': 'システムの音声サービスを現在利用できません',
  '语音识别被系统拒绝了': 'システムが音声認識を拒否しました',
  '语音识别正忙，稍等一下': '音声認識が混み合っています。少々お待ちください',
  '识别请求太频繁，稍后再试': '認識リクエストが多すぎます。しばらくしてからお試しください',
  '这台设备不支持这个语言的语音识别':
      'この端末は、この言語の音声認識に対応していません',
  '麦克风没有声音': 'マイクが音声を拾えませんでした',
  '系统说不准能不能用语音识别':
      'システムが音声認識を使えるか判断できません',

  // —— 验收页 ——
  'AI 识别出 {n} 条': 'AI が {n} 件を抽出しました',
  '全选': 'すべて選択',
  '全不选': 'すべて解除',
  '确认后才会加入清单，改错了直接在这里改。':
      '確認するまで追加されません。書き直すならここで編集できます。',
  '确认后才加进清单，改错了直接在这里改':
      '確認するまで追加されません。ここで直せます',
  '添加 {n} 条': '{n} 件を追加',
  '已加入「{title}」': '「{title}」を追加しました',
  '没有时间': '時刻なし',
  '到点提醒': '時間ちょうど',
  '提前 {n} 分钟': '{n} 分前',
  '提前 {n} 小时': '{n} 時間前',
  '提前 {n} 天': '{n} 日前',

  // —— 设置页 ——
  'AI 智能录入': 'AI スマート入力',
  '添加方式': '追加方法',
  '「+」点开之后走哪条路。手动输入就是一直以来的那张纸。':
      '「+」を押したあとの動作。手動入力はこれまでと同じ用紙です。',
  '手动输入': '手動入力',
  '启用 AI 智能录入': 'AI スマート入力を有効にする',
  '接口地址': '接続先 URL',
  'API 密钥': 'API キー',
  '模型': 'モデル',
  '看图模型（留空就用上面那个）': '画像用モデル（空欄なら上のモデル）',
  '语音转文字模型（如 whisper-1）': '音声→文字モデル（例：whisper-1）',
  '系统语音识别用不了时，录音会发到上面这个接口转成文字。': '端末の音声認識が使えないときは、録音がこの接続先へ送られて文字になります。',
  '测试中…': 'テスト中…',
  '连接正常': '接続は正常です',
  '测试失败': 'テストに失敗しました',
  '内容会直接发到你填的接口，作者没有服务器；密钥只存在这台手机上，不会同步到网盘。':
      '内容は設定した接続先へ直接送られます。作者のサーバーは介在しません。キーはこの端末にだけ保存され、クラウドには同期されません。',
};

const Map<String, String> aiEs = {
  // —— 采集面板 ——
  '智能录入': 'Captura inteligente',
  '说一段话、拍张照或丢个文件，AI 拆成清单后由你确认。':
      'Di algo, haz una foto o suelta un archivo; la IA lo divide en una lista y tú lo confirmas.',
  '正在听…（再点一下结束）': 'Escuchando… (toca otra vez para parar)',
  '正在听…': 'Escuchando…',
  '已停止，点这里再说': 'Detenido: toca aquí para volver a hablar',
  '正在转写…': 'Transcribiendo…',
  '正在录音，说完点这里': 'Grabando: toca aquí al terminar',
  '系统识别不可用，点这里录音转文字':
      'El reconocimiento del sistema no está disponible: toca para grabar y transcribir',
  '录不了音，检查麦克风权限': 'No se puede grabar; revisa el permiso de micrófono',
  '更多方式': 'Más formas',
  'AI 识别': 'Leer con IA',
  '先说点什么，或者输入一句': 'Escribe o di algo primero',
  '这个接口没有语音转写，换一个支持的服务，或装个语音识别引擎':
      'Este endpoint no tiene voz a texto; usa uno que sí lo tenga o instala un motor de voz',
  '转写模型不对，检查设置里的「语音转文字模型」':
      'El modelo de transcripción fue rechazado; revisa «Modelo de voz a texto» en Ajustes',
  '填好下面这些，「+」里就能用语音、拍照和文件。':
      'Rellena esto y el «+» tendrá voz, cámara y archivos.',
  '添加': 'Añadir',
  '没有听清，再说一遍试试': 'No se ha entendido; dilo otra vez',
  '本机识别，不联网': 'Reconocimiento en el dispositivo, sin red',
  '点一下开始说话': 'Toca para hablar',
  '点这里继续说': 'Toca aquí para seguir hablando',
  '系统识别不可用': 'El reconocimiento del sistema no está disponible',
  '说的话会出现在这里，可以直接改': 'Lo que digas aparece aquí; puedes editarlo',
  '说点什么，会自动识别': 'Di algo; se reconoce solo',
  '照片识别': 'Desde una foto',
  '拍照识别': 'Hacer una foto',
  '文件识别': 'Desde un archivo',
  '复制链接': 'Pegar un enlace',
  'AI 正在识别…': 'La IA está leyendo…',
  '停下来就会自动识别': 'Se reconoce solo cuando te detienes',
  '重新识别': 'Reintentar',
  '剪贴板里没有内容': 'El portapapeles está vacío',
  '正在读取链接…': 'Leyendo el enlace…',
  '这不是一个能打开的链接': 'Eso no es un enlace que se pueda abrir',
  '打不开这个链接，检查一下网络':
      'No se puede abrir el enlace; revisa tu red',
  '这个链接打不开': 'Ese enlace no se abre',
  '这个链接不是网页，读不了正文':
      'Ese enlace no es una página web, así que no hay texto que leer',
  '这个页面没有可读的文字': 'Esa página no tiene texto legible',
  '读不了这个链接：{msg}': 'No se pudo leer el enlace: {msg}',
  'AI 接口还没配置，去设置里填一下':
      'El endpoint de IA aún no está configurado: rellénalo en Ajustes',
  '内容会直接发给你填的接口，作者没有服务器。':
      'El contenido va directo al endpoint que indiques; el autor no tiene servidor.',
  '需要麦克风权限': 'Se necesita permiso de micrófono',
  '语音识别没有成功，请再试一次':
      'El reconocimiento de voz no funcionó; inténtalo otra vez',
  '选图片失败：{msg}': 'No se pudo elegir la imagen: {msg}',
  '这个文件是空的': 'Este archivo está vacío',
  '只支持图片和文本文件': 'Solo se admiten imágenes y archivos de texto',
  '先说点什么，或者选一张图片': 'Di algo o elige una imagen',
  'AI 接口还没配置': 'El endpoint de IA aún no está configurado',
  '连不上接口，检查一下网络':
      'No se pudo conectar con el endpoint; revisa tu red',
  '接口返回错误，检查密钥和模型名':
      'El endpoint devolvió un error; comprueba la clave y el nombre del modelo',
  '模型没有返回内容': 'El modelo no devolvió nada',
  '返回格式看不懂，再试一次': 'No se pudo leer la respuesta; inténtalo otra vez',
  '没有识别出任务': 'No se encontró ninguna tarea',
  '识别失败：{msg}': 'Falló el reconocimiento: {msg}',

  // —— 语音识别的具体报错 ——
  '这台手机没装语音识别引擎，装上后这里会自动出现录音':
      'Este móvil no tiene motor de voz; al instalarlo, aquí aparecerá la grabación',
  '没听清，再说一遍试试': 'No se ha entendido; inténtalo otra vez',
  '没有听到声音': 'No se ha recogido ningún sonido',
  '语音识别连不上网络，检查一下网络':
      'El reconocimiento de voz no llega a la red; revisa tu conexión',
  '系统语音服务暂时不可用':
      'El servicio de voz del sistema no está disponible ahora mismo',
  '语音识别被系统拒绝了': 'El sistema rechazó el reconocimiento de voz',
  '语音识别正忙，稍等一下': 'El reconocimiento de voz está ocupado; espera un momento',
  '识别请求太频繁，稍后再试':
      'Demasiadas peticiones de reconocimiento; inténtalo más tarde',
  '这台设备不支持这个语言的语音识别':
      'Este dispositivo no admite el reconocimiento de voz para este idioma',
  '麦克风没有声音': 'El micrófono no recogió nada',
  '系统说不准能不能用语音识别':
      'El sistema no puede saber si el reconocimiento de voz funciona aquí',

  // —— 验收页 ——
  'AI 识别出 {n} 条': 'La IA encontró {n} elementos',
  '全选': 'Seleccionar todo',
  '全不选': 'Quitar todo',
  '确认后才会加入清单，改错了直接在这里改。':
      'No se añade nada hasta que confirmes; corrige aquí lo que quieras.',
  '确认后才加进清单，改错了直接在这里改':
      'No se añade nada hasta que confirmes; edítalo aquí',
  '添加 {n} 条': 'Añadir {n} elementos',
  '已加入「{title}」': '«{title}» añadido',
  '没有时间': 'Sin hora',
  '到点提醒': 'Justo a la hora',
  '提前 {n} 分钟': '{n} min antes',
  '提前 {n} 小时': '{n} h antes',
  '提前 {n} 天': '{n} d antes',

  // —— 设置页 ——
  'AI 智能录入': 'Captura inteligente con IA',
  '添加方式': 'Cómo añadir',
  '「+」点开之后走哪条路。手动输入就是一直以来的那张纸。':
      'Qué se abre al pulsar «+». La entrada manual es la misma hoja de siempre.',
  '手动输入': 'Entrada manual',
  '启用 AI 智能录入': 'Activar la captura inteligente con IA',
  '接口地址': 'Dirección del endpoint',
  'API 密钥': 'Clave de API',
  '模型': 'Modelo',
  '看图模型（留空就用上面那个）':
      'Modelo de visión (déjalo vacío para reutilizar el de arriba)',
  '语音转文字模型（如 whisper-1）':
      'Modelo de voz a texto (p. ej. whisper-1)',
  '系统语音识别用不了时，录音会发到上面这个接口转成文字。':
      'Cuando el reconocimiento del sistema no sirve, la grabación va a este endpoint para transcribirse.',
  '测试中…': 'Probando…',
  '连接正常': 'La conexión funciona',
  '测试失败': 'La prueba falló',
  '内容会直接发到你填的接口，作者没有服务器；密钥只存在这台手机上，不会同步到网盘。':
      'El contenido va directo al endpoint que indiques; el autor no tiene servidor. La clave se queda en este móvil y no se sincroniza con tu nube.',
};

const Map<String, String> aiFr = {
  // —— 采集面板 ——
  '智能录入': 'Saisie intelligente',
  '说一段话、拍张照或丢个文件，AI 拆成清单后由你确认。':
      'Parlez, prenez une photo ou déposez un fichier ; l’IA le découpe en liste et vous confirmez.',
  '正在听…（再点一下结束）': 'À l’écoute… (touchez encore pour arrêter)',
  '正在听…': 'À l’écoute…',
  '已停止，点这里再说': 'Arrêté — touchez ici pour reprendre',
  '正在转写…': 'Transcription…',
  '正在录音，说完点这里': 'Enregistrement — touchez ici quand vous avez fini',
  '系统识别不可用，点这里录音转文字':
      'La reconnaissance du système est indisponible — touchez pour enregistrer et transcrire',
  '录不了音，检查麦克风权限':
      'Impossible d’enregistrer ; vérifiez l’autorisation du micro',
  '更多方式': 'Autres façons',
  'AI 识别': 'Lire avec l’IA',
  '先说点什么，或者输入一句': 'Écrivez ou dites d’abord quelque chose',
  '这个接口没有语音转写，换一个支持的服务，或装个语音识别引擎':
      'Ce point d’accès n’offre pas la transcription ; utilisez-en un qui le fait, ou installez un moteur vocal',
  '转写模型不对，检查设置里的「语音转文字模型」':
      'Le modèle de transcription a été refusé ; vérifiez « Modèle voix vers texte » dans les réglages',
  '填好下面这些，「+」里就能用语音、拍照和文件。':
      'Remplissez ceci et le « + » aura la voix, l’appareil photo et les fichiers.',
  '添加': 'Ajouter',
  '没有听清，再说一遍试试': 'C’est mal passé, répétez',
  '本机识别，不联网': 'Reconnaissance sur l’appareil, sans réseau',
  '点一下开始说话': 'Touchez pour parler',
  '点这里继续说': 'Touchez ici pour continuer à parler',
  '系统识别不可用': 'La reconnaissance du système est indisponible',
  '说的话会出现在这里，可以直接改':
      'Ce que vous dites s’affiche ici ; vous pouvez le modifier',
  '说点什么，会自动识别': 'Dites quelque chose ; la reconnaissance se lance seule',
  '照片识别': 'Depuis une photo',
  '拍照识别': 'Prendre une photo',
  '文件识别': 'Depuis un fichier',
  '复制链接': 'Coller un lien',
  'AI 正在识别…': 'L’IA analyse…',
  '停下来就会自动识别': 'La reconnaissance démarre dès que vous vous arrêtez',
  '重新识别': 'Réessayer',
  '剪贴板里没有内容': 'Le presse-papiers est vide',
  '正在读取链接…': 'Lecture du lien…',
  '这不是一个能打开的链接': 'Ce n’est pas un lien ouvrable',
  '打不开这个链接，检查一下网络':
      'Impossible d’ouvrir ce lien ; vérifiez votre réseau',
  '这个链接打不开': 'Ce lien ne s’ouvre pas',
  '这个链接不是网页，读不了正文':
      'Ce lien n’est pas une page web : il n’y a pas de texte à lire',
  '这个页面没有可读的文字': 'Cette page n’a aucun texte lisible',
  '读不了这个链接：{msg}': 'Impossible de lire ce lien : {msg}',
  'AI 接口还没配置，去设置里填一下':
      'Le point d’accès IA n’est pas encore configuré — remplissez-le dans les réglages',
  '内容会直接发给你填的接口，作者没有服务器。':
      'Le contenu part directement vers le point d’accès que vous avez saisi ; l’auteur n’a aucun serveur.',
  '需要麦克风权限': 'Autorisation de microphone requise',
  '语音识别没有成功，请再试一次':
      'La reconnaissance vocale n’a pas fonctionné, veuillez réessayer',
  '选图片失败：{msg}': 'Impossible de choisir l’image : {msg}',
  '这个文件是空的': 'Ce fichier est vide',
  '只支持图片和文本文件': 'Seuls les images et les fichiers texte sont pris en charge',
  '先说点什么，或者选一张图片': 'Dites quelque chose ou choisissez une image',
  'AI 接口还没配置': 'Le point d’accès IA n’est pas encore configuré',
  '连不上接口，检查一下网络':
      'Impossible de joindre le point d’accès ; vérifiez votre réseau',
  '接口返回错误，检查密钥和模型名':
      'Le point d’accès a renvoyé une erreur ; vérifiez la clé et le nom du modèle',
  '模型没有返回内容': 'Le modèle n’a rien renvoyé',
  '返回格式看不懂，再试一次': 'Réponse illisible — réessayez',
  '没有识别出任务': 'Aucune tâche détectée',
  '识别失败：{msg}': 'Échec de la reconnaissance : {msg}',

  // —— 语音识别的具体报错 ——
  '这台手机没装语音识别引擎，装上后这里会自动出现录音':
      'Cet appareil n’a pas de moteur vocal ; une fois installé, l’enregistrement apparaîtra ici',
  '没听清，再说一遍试试': 'C’est mal passé, réessayez',
  '没有听到声音': 'Aucun son n’a été capté',
  '语音识别连不上网络，检查一下网络':
      'La reconnaissance vocale n’atteint pas le réseau ; vérifiez votre connexion',
  '系统语音服务暂时不可用':
      'Le service vocal du système est indisponible pour le moment',
  '语音识别被系统拒绝了': 'Le système a refusé la reconnaissance vocale',
  '语音识别正忙，稍等一下': 'La reconnaissance vocale est occupée ; un instant',
  '识别请求太频繁，稍后再试':
      'Trop de demandes de reconnaissance ; réessayez plus tard',
  '这台设备不支持这个语言的语音识别':
      'Cet appareil ne prend pas en charge la reconnaissance vocale pour cette langue',
  '麦克风没有声音': 'Le microphone n’a rien capté',
  '系统说不准能不能用语音识别':
      'Le système ne sait pas dire si la reconnaissance vocale fonctionne ici',

  // —— 验收页 ——
  'AI 识别出 {n} 条': 'L’IA a trouvé {n} éléments',
  '全选': 'Tout sélectionner',
  '全不选': 'Tout désélectionner',
  '确认后才会加入清单，改错了直接在这里改。':
      'Rien n’est ajouté avant votre confirmation ; corrigez ici ce qu’il faut.',
  '确认后才加进清单，改错了直接在这里改':
      'Rien n’est ajouté avant votre confirmation ; corrigez-le ici',
  '添加 {n} 条': 'Ajouter {n} éléments',
  '已加入「{title}」': '« {title} » ajouté',
  '没有时间': 'Pas d’heure',
  '到点提醒': 'À l’heure exacte',
  '提前 {n} 分钟': '{n} min avant',
  '提前 {n} 小时': '{n} h avant',
  '提前 {n} 天': '{n} j avant',

  // —— 设置页 ——
  'AI 智能录入': 'Saisie intelligente par IA',
  '添加方式': 'Mode de saisie',
  '「+」点开之后走哪条路。手动输入就是一直以来的那张纸。':
      'Ce qui s’ouvre quand vous touchez « + ». La saisie manuelle est la même feuille que d’habitude.',
  '手动输入': 'Saisie manuelle',
  '启用 AI 智能录入': 'Activer la saisie intelligente par IA',
  '接口地址': 'Adresse du point d’accès',
  'API 密钥': 'Clé d’API',
  '模型': 'Modèle',
  '看图模型（留空就用上面那个）':
      'Modèle vision (laissez vide pour réutiliser celui du dessus)',
  '语音转文字模型（如 whisper-1）':
      'Modèle voix vers texte (p. ex. whisper-1)',
  '系统语音识别用不了时，录音会发到上面这个接口转成文字。':
      'Quand la reconnaissance du système est inutilisable, l’enregistrement part vers ce point d’accès pour être transcrit.',
  '测试中…': 'Test en cours…',
  '连接正常': 'La connexion fonctionne',
  '测试失败': 'Échec du test',
  '内容会直接发到你填的接口，作者没有服务器；密钥只存在这台手机上，不会同步到网盘。':
      'Le contenu part directement vers le point d’accès que vous avez saisi ; l’auteur n’a aucun serveur. La clé reste sur ce téléphone et n’est jamais synchronisée avec votre cloud.',
};

const Map<String, String> aiDe = {
  // —— 采集面板 ——
  '智能录入': 'Intelligente Erfassung',
  '说一段话、拍张照或丢个文件，AI 拆成清单后由你确认。':
      'Sag einen Satz, mach ein Foto oder wirf eine Datei hin – die KI zerlegt das in eine Liste, du bestätigst.',
  '正在听…（再点一下结束）': 'Ich höre zu… (noch einmal tippen zum Stoppen)',
  '正在听…': 'Ich höre zu…',
  '已停止，点这里再说': 'Gestoppt – hier tippen, um weiterzusprechen',
  '正在转写…': 'Wird umgeschrieben…',
  '正在录音，说完点这里': 'Aufnahme läuft – hier tippen, wenn du fertig bist',
  '系统识别不可用，点这里录音转文字':
      'Systemerkennung nicht verfügbar – hier tippen zum Aufnehmen und Umschreiben',
  '录不了音，检查麦克风权限':
      'Aufnahme nicht möglich – prüfe die Mikrofonberechtigung',
  '更多方式': 'Weitere Wege',
  'AI 识别': 'Mit KI lesen',
  '先说点什么，或者输入一句': 'Sag oder tippe zuerst etwas',
  '这个接口没有语音转写，换一个支持的服务，或装个语音识别引擎':
      'Dieser Endpunkt hat kein Sprache-zu-Text; nimm einen, der es kann, oder installiere eine Spracherkennung',
  '转写模型不对，检查设置里的「语音转文字模型」':
      'Das Transkriptionsmodell wurde abgelehnt; prüfe „Sprache-zu-Text-Modell“ in den Einstellungen',
  '填好下面这些，「+」里就能用语音、拍照和文件。':
      'Fülle das aus, dann hat das „+“ Sprache, Kamera und Dateien.',
  '添加': 'Hinzufügen',
  '没有听清，再说一遍试试': 'Nicht verstanden – bitte noch einmal',
  '本机识别，不联网': 'Erkennung auf dem Gerät, ohne Netzwerk',
  '点一下开始说话': 'Tippen und sprechen',
  '点这里继续说': 'Hier tippen, um weiterzusprechen',
  '系统识别不可用': 'Systemerkennung nicht verfügbar',
  '说的话会出现在这里，可以直接改':
      'Was du sagst erscheint hier – ändere es direkt',
  '说点什么，会自动识别': 'Sag etwas – es erkennt von selbst',
  '照片识别': 'Vom Foto',
  '拍照识别': 'Foto aufnehmen',
  '文件识别': 'Von einer Datei',
  '复制链接': 'Link einfügen',
  'AI 正在识别…': 'Die KI liest gerade…',
  '停下来就会自动识别': 'Erkennt von selbst, sobald du aufhörst',
  '重新识别': 'Erneut versuchen',
  '剪贴板里没有内容': 'Die Zwischenablage ist leer',
  '正在读取链接…': 'Link wird gelesen…',
  '这不是一个能打开的链接': 'Das ist kein Link, der sich öffnen lässt',
  '打不开这个链接，检查一下网络':
      'Der Link lässt sich nicht öffnen – prüfe dein Netzwerk',
  '这个链接打不开': 'Dieser Link lässt sich nicht öffnen',
  '这个链接不是网页，读不了正文':
      'Dieser Link ist keine Webseite, es gibt also keinen Text zu lesen',
  '这个页面没有可读的文字': 'Diese Seite hat keinen lesbaren Text',
  '读不了这个链接：{msg}': 'Link konnte nicht gelesen werden: {msg}',
  'AI 接口还没配置，去设置里填一下':
      'Der KI-Endpunkt ist noch nicht eingerichtet – trage ihn unter Einstellungen ein',
  '内容会直接发给你填的接口，作者没有服务器。':
      'Der Inhalt geht direkt an den von dir angegebenen Endpunkt; der Autor betreibt keinen Server.',
  '需要麦克风权限': 'Mikrofonzugriff erforderlich',
  '语音识别没有成功，请再试一次':
      'Die Spracherkennung hat nicht geklappt, bitte versuche es erneut',
  '选图片失败：{msg}': 'Bild konnte nicht gewählt werden: {msg}',
  '这个文件是空的': 'Diese Datei ist leer',
  '只支持图片和文本文件': 'Es werden nur Bilder und Textdateien unterstützt',
  '先说点什么，或者选一张图片': 'Sag etwas oder wähle ein Bild',
  'AI 接口还没配置': 'Der KI-Endpunkt ist noch nicht eingerichtet',
  '连不上接口，检查一下网络':
      'Endpunkt nicht erreichbar – prüfe dein Netzwerk',
  '接口返回错误，检查密钥和模型名':
      'Der Endpunkt hat einen Fehler gemeldet – prüfe Schlüssel und Modellnamen',
  '模型没有返回内容': 'Das Modell hat nichts zurückgegeben',
  '返回格式看不懂，再试一次': 'Antwort nicht lesbar – bitte erneut versuchen',
  '没有识别出任务': 'Keine Aufgaben erkannt',
  '识别失败：{msg}': 'Erkennung fehlgeschlagen: {msg}',

  // —— 语音识别的具体报错 ——
  '这台手机没装语音识别引擎，装上后这里会自动出现录音':
      'Dieses Handy hat keine Spracherkennungs-Engine; ist eine installiert, erscheint hier die Aufnahme',
  '没听清，再说一遍试试': 'Das wurde nicht verstanden – bitte erneut versuchen',
  '没有听到声音': 'Es wurde kein Ton aufgenommen',
  '语音识别连不上网络，检查一下网络':
      'Die Spracherkennung erreicht das Netzwerk nicht – prüfe deine Verbindung',
  '系统语音服务暂时不可用':
      'Der Sprachdienst des Systems ist gerade nicht verfügbar',
  '语音识别被系统拒绝了': 'Das System hat die Spracherkennung abgelehnt',
  '语音识别正忙，稍等一下': 'Die Spracherkennung ist beschäftigt – einen Moment',
  '识别请求太频繁，稍后再试':
      'Zu viele Erkennungsanfragen – bitte später erneut versuchen',
  '这台设备不支持这个语言的语音识别':
      'Dieses Gerät unterstützt keine Spracherkennung für diese Sprache',
  '麦克风没有声音': 'Das Mikrofon hat nichts aufgenommen',
  '系统说不准能不能用语音识别':
      'Das System kann nicht sagen, ob Spracherkennung hier funktioniert',

  // —— 验收页 ——
  'AI 识别出 {n} 条': 'Die KI hat {n} Einträge gefunden',
  '全选': 'Alle auswählen',
  '全不选': 'Alle abwählen',
  '确认后才会加入清单，改错了直接在这里改。':
      'Bis zur Bestätigung wird nichts hinzugefügt; ändere es direkt hier.',
  '确认后才加进清单，改错了直接在这里改':
      'Erst nach dem Bestätigen in der Liste; hier direkt ändern',
  '添加 {n} 条': '{n} Einträge hinzufügen',
  '已加入「{title}」': '„{title}“ hinzugefügt',
  '没有时间': 'Keine Uhrzeit',
  '到点提醒': 'Pünktlich',
  '提前 {n} 分钟': '{n} Min. vorher',
  '提前 {n} 小时': '{n} Std. vorher',
  '提前 {n} 天': '{n} T. vorher',

  // —— 设置页 ——
  'AI 智能录入': 'Intelligente KI-Erfassung',
  '添加方式': 'Art der Eingabe',
  '「+」点开之后走哪条路。手动输入就是一直以来的那张纸。':
      'Was sich beim Tippen auf „+“ öffnet. Die manuelle Eingabe ist dasselbe Blatt wie immer.',
  '手动输入': 'Manuelle Eingabe',
  '启用 AI 智能录入': 'Intelligente KI-Erfassung aktivieren',
  '接口地址': 'Endpunkt-Adresse',
  'API 密钥': 'API-Schlüssel',
  '模型': 'Modell',
  '看图模型（留空就用上面那个）':
      'Vision-Modell (leer lassen, um das obige zu verwenden)',
  '语音转文字模型（如 whisper-1）':
      'Sprache-zu-Text-Modell (z. B. whisper-1)',
  '系统语音识别用不了时，录音会发到上面这个接口转成文字。':
      'Wenn die Systemerkennung nicht nutzbar ist, geht die Aufnahme an diesen Endpunkt und wird dort umgeschrieben.',
  '测试中…': 'Wird getestet…',
  '连接正常': 'Die Verbindung funktioniert',
  '测试失败': 'Test fehlgeschlagen',
  '内容会直接发到你填的接口，作者没有服务器；密钥只存在这台手机上，不会同步到网盘。':
      'Der Inhalt geht direkt an den von dir angegebenen Endpunkt; der Autor betreibt keinen Server. Der Schlüssel bleibt auf diesem Handy und wird nie in deine Cloud synchronisiert.',
};
