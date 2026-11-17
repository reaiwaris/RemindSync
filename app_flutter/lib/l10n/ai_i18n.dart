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
  '本机识别，不联网': 'On-device recognition, no network',
  '点一下开始说话': 'Tap to speak',
  '说的话会出现在这里，可以直接改':
      'What you said shows up here — edit it freely',
  '选图片': 'Choose an image',
  '拍照': 'Take a photo',
  '选文件': 'Choose a file',
  '识别成清单': 'Turn into a list',
  'AI 正在识别…': 'AI is reading…',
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

  // —— 验收页 ——
  'AI 识别出 {n} 条': 'AI found {n} items',
  '全选': 'Select all',
  '全不选': 'Clear all',
  '确认后才会加入清单，改错了直接在这里改。':
      'Nothing is added until you confirm — fix anything right here.',
  '添加 {n} 条': 'Add {n} items',
  '没有时间': 'No time',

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
  '本机识别，不联网': '端末内で認識（通信なし）',
  '点一下开始说话': 'タップして話す',
  '说的话会出现在这里，可以直接改': '話した内容がここに出ます。そのまま編集できます',
  '选图片': '画像を選ぶ',
  '拍照': '撮影',
  '选文件': 'ファイルを選ぶ',
  '识别成清单': 'リストに変換',
  'AI 正在识别…': 'AI が解析中…',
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

  // —— 验收页 ——
  'AI 识别出 {n} 条': 'AI が {n} 件を抽出しました',
  '全选': 'すべて選択',
  '全不选': 'すべて解除',
  '确认后才会加入清单，改错了直接在这里改。':
      '確認するまで追加されません。書き直すならここで編集できます。',
  '添加 {n} 条': '{n} 件を追加',
  '没有时间': '時刻なし',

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
  '本机识别，不联网': 'Reconocimiento en el dispositivo, sin red',
  '点一下开始说话': 'Toca para hablar',
  '说的话会出现在这里，可以直接改': 'Lo que digas aparece aquí; puedes editarlo',
  '选图片': 'Elegir imagen',
  '拍照': 'Hacer una foto',
  '选文件': 'Elegir archivo',
  '识别成清单': 'Convertir en una lista',
  'AI 正在识别…': 'La IA está leyendo…',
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

  // —— 验收页 ——
  'AI 识别出 {n} 条': 'La IA encontró {n} elementos',
  '全选': 'Seleccionar todo',
  '全不选': 'Quitar todo',
  '确认后才会加入清单，改错了直接在这里改。':
      'No se añade nada hasta que confirmes; corrige aquí lo que quieras.',
  '添加 {n} 条': 'Añadir {n} elementos',
  '没有时间': 'Sin hora',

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
  '本机识别，不联网': 'Reconnaissance sur l’appareil, sans réseau',
  '点一下开始说话': 'Touchez pour parler',
  '说的话会出现在这里，可以直接改':
      'Ce que vous dites s’affiche ici ; vous pouvez le modifier',
  '选图片': 'Choisir une image',
  '拍照': 'Prendre une photo',
  '选文件': 'Choisir un fichier',
  '识别成清单': 'Transformer en liste',
  'AI 正在识别…': 'L’IA analyse…',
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

  // —— 验收页 ——
  'AI 识别出 {n} 条': 'L’IA a trouvé {n} éléments',
  '全选': 'Tout sélectionner',
  '全不选': 'Tout désélectionner',
  '确认后才会加入清单，改错了直接在这里改。':
      'Rien n’est ajouté avant votre confirmation ; corrigez ici ce qu’il faut.',
  '添加 {n} 条': 'Ajouter {n} éléments',
  '没有时间': 'Pas d’heure',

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
  '本机识别，不联网': 'Erkennung auf dem Gerät, ohne Netzwerk',
  '点一下开始说话': 'Tippen und sprechen',
  '说的话会出现在这里，可以直接改':
      'Was du sagst erscheint hier – ändere es direkt',
  '选图片': 'Bild wählen',
  '拍照': 'Foto aufnehmen',
  '选文件': 'Datei wählen',
  '识别成清单': 'In eine Liste umwandeln',
  'AI 正在识别…': 'Die KI liest gerade…',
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

  // —— 验收页 ——
  'AI 识别出 {n} 条': 'Die KI hat {n} Einträge gefunden',
  '全选': 'Alle auswählen',
  '全不选': 'Alle abwählen',
  '确认后才会加入清单，改错了直接在这里改。':
      'Bis zur Bestätigung wird nichts hinzugefügt; ändere es direkt hier.',
  '添加 {n} 条': '{n} Einträge hinzufügen',
  '没有时间': 'Keine Uhrzeit',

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
  '测试中…': 'Wird getestet…',
  '连接正常': 'Die Verbindung funktioniert',
  '测试失败': 'Test fehlgeschlagen',
  '内容会直接发到你填的接口，作者没有服务器；密钥只存在这台手机上，不会同步到网盘。':
      'Der Inhalt geht direkt an den von dir angegebenen Endpunkt; der Autor betreibt keinen Server. Der Schlüssel bleibt auf diesem Handy und wird nie in deine Cloud synchronisiert.',
};
