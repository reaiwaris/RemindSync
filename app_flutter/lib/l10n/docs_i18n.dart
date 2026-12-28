/// 使用手册 / 隐私说明 / 免责声明的多语言整篇译文。
///
/// 这三篇都是长文，逐句塞进词条表会失去段落结构，所以每一门语言各存一整篇，
/// 界面按语言挑选（见 `pickDoc`）。
///
/// 简体中文用原文，繁体走 `toHant()` 逐字转换，其余语言用这里的译文——
/// 译文齐了，界面上就不会出现「另一种语言」的长文。
///
/// 文中的菜单路径（设置 → 权限 → …）与各语言界面里的实际写法一致，
/// 以 `lib/l10n/languages.dart` 的词条为准。
library;

import 'app_locale.dart';
import 'languages.dart';

/// 按当前语言挑一篇长文档。
String pickDoc({
  required AppLocale locale,
  required String zh,
  required String en,
  required String ja,
  required String es,
  required String fr,
  required String de,
}) {
  switch (locale) {
    case AppLocale.zhHans:
      return zh;
    case AppLocale.zhHant:
      return toHant(zh);
    case AppLocale.ja:
      return ja;
    case AppLocale.es:
      return es;
    case AppLocale.fr:
      return fr;
    case AppLocale.de:
      return de;
    case AppLocale.en:
    case AppLocale.system:
      return en;
  }
}

// ───────────────────────────── 使用手册 ─────────────────────────────

const String manualJa = r"""
RemindSync ユーザーガイド
対象バージョン：スマホ 1.8.x / デスクトップ 1.3.x
最終更新：2026-10-22
本文はスマホとデスクトップ両方の機能を対象とします。「スマホ」「デスクトップ」と書かれた手順は、その端にだけある操作です。

一、タスクを追加する
1. スマホ：ホーム画面右下の ＋ をタップし、入力欄に一文入力すれば保存できます。
   文から時刻やリマインダーを自動で読み取れるのは中国語の文だけです。日本語など
   他の言語では、下の「時刻」欄で設定してください（中国語の「明天下午三点提醒我交方案」
   なら時刻・リマインダー・タイトルを自動で認識します）。
2. 入力欄の下のツールで細かく調整できます：リスト、リマインダー、繰り返し、時刻、詳細編集。
3. デスクトップ：上部バーの ＋、またはショートカット Ctrl+Shift+K でクイック追加。
4. クリップボードから認識：文章（例：「今夜8時に荷物を受け取る」）をコピーしてアプリに
   戻ると、タスクを作ろうか尋ねます。「設定 → 権限」で「アクセシビリティサービス」を
   有効にしている場合は、他のアプリでコピーした際もクイックカードが表示されます。
   複数行の場合は1行目がタイトル、残りがメモになります。時刻がなくても作成でき、
   リマインダーの既定は1時間後です。カード上で変更できます。
5. AI スマート入力（任意、既定ではオフ）：「設定 → AI スマート入力」で「追加方法」を
   「AI スマート入力」に切り替え、エンドポイント・API キー・モデル名を入力して保存します
   （OpenAI 互換プロトコルのサービスなら何でも可）。「テスト接続」で確認できます。
   その後 ＋ をタップすると「スマート入力」のパネルが開き、**開いたと同時に録音が始まり**、
   下の波形が動きます（丸いボタンをもう一度タップすると止まります）。入力欄の下には
   **写真から・撮影・ファイルから・リンク貼付** の4つの入口があります。「リンク貼付」は
   単なる貼り付けではありません：クリップボードが URL なら、アプリが**そのページを
   取得して本文を取り出し**、そこから項目を拾います（URL の文字列だけではモデルは
   推測するしかありません）。そのまま入力しても
   よく、テキストファイルの内容は自動的に本文へ入ります。
   **押すボタンはありません**：話すのをやめるか、入力を止めて少し経つと、内容が自動で
   AI へ送られます。AI が項目に分けると確認画面が出ます。項目ごとに見て、書き換えて、
   不要なものは外し、「n 件を追加」をタップして初めて登録されます。
   AI は重要度も判断します：優先度、強いリマインダー（全画面通知）が要るか、
   どれだけ前に知らせるか（「空港に2時間前」なら120分前）。いずれも確認画面に出るので、
   タップひとつで直せます。
6. エンドポイントとキーはこの端末にだけ保存され、クラウドには同期されません。
   端末を替えるときはもう一度入力してください。音声はまず端末内で認識されます
   （画面には「端末内で認識（通信なし）」と表示）。システム認識しか使えない場合、
   音声はシステム音声サービス側で扱われる可能性があり、その旨も画面に表示されます。
   端末に音声認識そのものが入っていない場合は画面にその旨が出て、他の入口はそのまま
   使えます（マイクだけが使えないだけで、入力・写真・ファイルは使えます）。

二、完了・編集・削除
1. スマホ：カードの左の丸をタップすれば完了。カード本体をタップすると編集。
2. デスクトップ：カードの右側にある角丸のチェックをタップで完了。マウスを重ねると
   編集と削除のボタンが出ます。完了済みの項目はタイトルに線を引き、未完了より淡く
   表示されます。
3. 削除は取り消せませんが、完了済みのタスクは「完了」で探せます。

三、リスト
1. 「設定 → タスク」で新しいリストを作れます。デスクトップはリストページの右上の
   「新規」です。
2. 各タスクは 1 つのリストに属し、リスト名はタスクと一緒に反対の端へ同期されます。
3. 今日ページの並び：期限超過 → 今日 → 近三日。リストページの並び：期限超過 →
   近七日 → その他。

四、リマインダー
1. タスクを編集するときの「リマインダー」ドロップダウンで前倒し時間を選べます
   （定時 / 5分前 / 1時間前…）。右側に任意の分数を入力して「追加」を押しても
   かまいません。1つのタスクに複数のリマインダーを付けられます。
2. 強いリマインダーは画面を点灯させ全画面で作動します。見過ごせない予定に。
3. リマインダーはシステムのアラームで動くので、アプリを終了しても鳴ります。ただし
   システムが「アラームとリマインダー」を制限していると時刻がずれます。
   システム設定 → アプリ → RemindSync → アラームとリマインダー で許可してください。
4. 中国系のシステムではさらに、自起動の許可、電池の制限なし、最近のタスクでのロックも
   必要です。設定 → 権限 で9つの権限の現在の状態が見えます。設定 → 通知 の
   「テスト通知」でその場で確認できます。

五、同期
1. 設定 → 同期：デバイス名、同期キーを入れ、次にサーバー URL、アカウント、
   アプリパスワードを入れます。
2. 反対の端に**同じ同期キー**を入れれば互通します。データは端末を離れた前に暗号化
   されるので、クラウド事業者はタスクの内容を見られません。
3. 頻度：端末側の変更は約1.5秒で推送され、反対側は最長1分以内に取得します。
   クラウドの制限（例：503）のときは5分止まってから再試行します。
4. 各デバイス名は「同期しているデバイス」の1行になります。記録を削除しても鍵は
   取り消されません。

六、外観
1. 設定 → テーマ：ライト / ダーク / システムに従う。ライトかダークを選ぶと
   システムには追従しなくなり、選択は記憶されます。システムに従うを選んだ場合は
   システムの設定に合わせて即座に切り替わります。
2. 設定 → 角丸：スライダーは 8–32、初期値は 8。「角丸を初期化」で 8 に戻せます。

七、デスクトップウィジェット（Android）
1. ホーム画面を長押し → ウィジェット → RemindSync で 1×4 / 4×2 から選べます。
2. 1×4 は直近の1件、4×2 は直近の期限超過（最大2件）と今日の予定を時刻順に最大5件表示します。角丸は 8〜24px で調整できます。
3. データが変わると自動的に更新されます。システムも少なくとも30分に1回は更新します。

八、バックアップと移行
1. 「設定 → バックアップと復元」→「.ics を書き出し」で、期限のあるタスクを
   標準カレンダーファイルとして保存できます。読み込みは .ics ファイルを選びます。
2. 端末を替えるときは、同じ同期キーを入れて1度同期するほうが、インポート／エクスポートより
   手間がかかりません。

九よくある質問
1. リマインダーが2〜3分遅れる：システムに「アラームとリマインダー」の権限が無く、
   不正確なアラームはまとめて発火します。
2. 両方の端末とも「同期済み」と出るのに相互に見えない：両端の**同期キーが同じか**、
   およびクラウドのフォルダーがどちらも dav/remindsync を指しているか確認してください。
3. ウィジェットに「RemindSync を開いてください」と出る：まだスナップショットにデータが
   書かれていません。アプリを数秒開けば解決します。
4. リスト名が「受信箱」になる：反対の端では内部 id しか同期しておらず、リスト名が補われると
   自動的に元に戻ります。
""";

const String manualEs = r"""
Guía de usuario de RemindSync
Versiones aplicables: móvil 1.8.x / escritorio 1.3.x
Última actualización: 2026-10-22
Este documento cubre todas las funciones de ambos extremos; los pasos marcados como «móvil» o «escritorio» solo existen en ese extremo.

1. Añadir una tarea
1. Móvil: toca el ＋ de abajo a la derecha y escribe una frase en el campo para guardarla.
   La extracción automática de la hora y del recordatorio solo entiende frases en chino;
   en los demás idiomas usa el campo Hora. (Una frase como «明天下午三点提醒我交方案» sí
   se reconoce, con hora, recordatorio y título).
2. Las herramientas bajo el campo de texto ajustan el detalle: lista, recordatorio,
   repetición, hora y editor completo.
3. Escritorio: el ＋ de la barra superior o el atajo Ctrl+Shift+K para añadir rápido.
4. Desde el portapapeles: copia un texto (por ejemplo «esta noche a las ocho recojo el
   paquete») y, al volver a la aplicación, te preguntará si quieres crear una tarea. Si
   activas el servicio de accesibilidad en Ajustes → Permisos, al copiar en otras
   aplicaciones también aparecerá una tarjeta de añadido rápido. La primera línea se
   convierte en el título y el resto en la nota; no hace falta indicar la hora (por
   defecto, una hora después) y se puede cambiar en la tarjeta.
5. Captura inteligente con IA (opcional, desactivada por defecto): en «Ajustes →
   Captura inteligente con IA» pon «Cómo añadir» en «Captura inteligente con IA»,
   escribe la dirección, la clave de API y el modelo (vale cualquier servicio
   compatible con OpenAI), guarda y opcionalmente pulsa «Test connection». A partir de
   ahí, el + abre una hoja de «Captura inteligente» que **empieza a grabar al
   instante** (una onda se mueve debajo): toca el botón redondo para parar. Debajo del
   cuadro de texto hay cuatro entradas: **desde una foto, hacer una foto, desde un
   archivo, pegar un enlace**. Lo último no es solo pegar: si el portapapeles trae una
   dirección web, la app **descarga esa página y saca el texto** para trabajar sobre
   él (una URL suelta solo haría adivinar al modelo). También puedes escribir
   directamente; el contenido de un archivo de texto se añade solo al texto.
   **No hay ningún botón que pulsar**: en
   cuanto dejas de hablar o de escribir un momento, la IA divide el contenido en
   elementos y aparece una página de revisión: repásalos, edítalos, desmarca lo que
   no quieras y solo «Añadir N elementos» los escribe en tu lista. La IA también
   decide la importancia: prioridad, si hace falta un recordatorio intenso (pantalla
   completa) y con cuánta antelación avisarte («dos horas antes del avión» son 120
   minutos). Todo se ve en la página de revisión y se cambia con un toque.
6. La dirección y la clave se quedan en este móvil y no se sincronizan con tu nube,
   así que en otro dispositivo tienes que escribirlas otra vez. La voz prefiere el
   reconocimiento en el propio dispositivo (la interfaz indica «Reconocimiento en el
   dispositivo, sin red»); si solo está disponible el reconocedor del sistema, el
   audio puede pasar por ese servicio, y la interfaz lo dice.

2. Completar, editar y eliminar
1. Móvil: toca el círculo de la izquierda de la tarjeta para completarla; toca el cuerpo
   para editarla.
2. Escritorio: la casilla redondeada de la derecha completa la tarea; al pasar el ratón
   aparecen los botones de editar y eliminar. Los elementos completados se tachan y se
   muestran más apagados.
3. El borrado no se puede deshacer, pero las tareas completadas se recuperan en
   «Completadas».

3. Listas
1. En «Ajustes → Tareas» se crea una lista nueva; en el escritorio, «Nueva» arriba a la
   derecha de la página de listas.
2. Cada tarea pertenece a una lista y el nombre de la lista se sincroniza con la tarea
   hacia el otro extremo.
3. Orden en Hoy: vencidas → hoy → próximos tres días. Orden en Listas: vencidas →
   últimos siete días → el resto.

4. Recordatorios
1. Al editar una tarea, elige el margen en el desplegable «Recordatorio» (a la hora /
   5 min antes / 1 hora antes…); también puedes escribir cualquier número de minutos a
   la derecha y pulsar «Añadir». Una tarea puede tener varios recordatorios.
2. Un recordatorio importante enciende la pantalla y ocupa toda ella.
3. Los recordatorios se apoyan en las alarmas del sistema, así que suenan aunque la
   aplicación esté cerrada; salvo que se haya denegado el permiso «Alarmas y recordatorios».
4. En algunos ROM chinos hay que permitir además el inicio automático, quitar la
   restricción de batería y fijar la app en los recientes. Ajustes → Permisos muestra el
   estado real de los nueve permisos, y Ajustes → Notificaciones incluye «Enviar un aviso
   de prueba» para comprobarlo en el momento.

5. Sincronización
1. Ajustes → Sincronización: nombre del dispositivo, clave de sincronización y después la
   URL del servidor, la cuenta y la contraseña de la aplicación.
2. El otro extremo necesita la **misma clave de sincronización**. Los datos se cifran
   antes de salir del dispositivo, así que el proveedor de la nube no puede leerlos.
3. Ritmo: los cambios locales se envían en unos 1,5 s; el otro extremo los descarga en
   menos de un minuto. Si la nube limita el tráfico (por ejemplo, un 503), la
   sincronización se pausa y reintenta más tarde.
4. El nombre de cada dispositivo es una fila de «Dispositivos sincronizados»; borrar
   esa fila no revoca la clave.

6. Apariencia
1. Ajustes → Tema: claro / oscuro / seguir al sistema. Si eliges claro u oscuro, deja de
   seguir al sistema; la elección se recuerda.
2. Ajustes → Esquinas: deslizador 8–32, valor por defecto 8; «Restablecer esquinas»
   vuelve a 8.

7. Widget de inicio (Android)
1. Mantén pulsado el inicio → widgets → RemindSync; hay 1×4 y 4×2.
2. El de 1×4 muestra lo siguiente; el de 4×2 es una lista redondeada con hasta dos
   tareas vencidas recientes y las de hoy por hora, hasta cinco filas. El radio se
   ajusta entre 8 y 24 px.
3. El widget se actualiza cuando cambian los datos y, como mínimo, cada 30 minutos.

8. Copia de seguridad y migración
1. En «Ajustes → Copia y restauración» → «Exportar .ics» puedes exportar las tareas con
   fecha como archivo de calendario estándar; para importar, elige un archivo .ics.
2. Al cambiar de dispositivo, introduce la misma clave y sincroniza una vez: es más
   sencillo que importar y exportar.

9. Preguntas frecuentes
1. Un recordatorio llega dos o tres minutos tarde: el sistema no ha dado el permiso
   «Alarmas y recordatorios» y las alarmas inexactas se agrupan.
2. Los dos lados dicen «sincronizado» pero no se ven nada: comprueba que ambos usen la
   **misma clave de sincronización** y que las carpetas apunten a dav/remindsync.
3. El widget pide «abre RemindSync una vez»: es que la instantánea aún no se ha escrito;
   abre la aplicación unos segundos.
4. El nombre de una lista aparece como «Bandeja de entrada»: el otro extremo solo
   sincronizó el id interno; volverá solo cuando se complete el nombre.
""";

const String manualFr = r"""
Guide de l'utilisateur RemindSync
Versions concernées : mobile 1.8.x / bureau 1.3.x
Dernière mise à jour : 2026-10-22
Ce guide décrit toutes les fonctions des deux versions ; les étapes signalées « mobile » ou « bureau » n’existent que de ce côté.

1. Ajouter une tâche
1. Mobile : touchez le ＋ en bas à droite et tapez une phrase dans le champ pour
   l’enregistrer.
   L’extraction automatique de l’heure et du rappel ne comprend que les phrases en
   chinois ; dans les autres langues, utilisez le champ Heure. (Une phrase comme
   «明天下午三点提醒我交方案» est bien reconnue, avec l’heure, le rappel et le titre.)
2. Les outils sous le champ affinent le tout : liste, rappel, répétition, heure et
   éditeur complet.
3. Bureau : le ＋ de la barre du haut ou le raccourci Ctrl+Shift+K pour l’ajout rapide.
4. Depuis le presse-papiers : copiez un texte (par exemple « ce soir à vingt heures je
   récupère le colis ») et, au retour dans l’application, l’application vous propose d’en
   faire une tâche. Si vous activez le service d’accessibilité dans Réglages →
   Autorisations, une carte d’ajout rapide apparaît aussi quand vous copiez dans une
   autre application. La première ligne devient le titre, le reste la note ; l’heure est
   facultative (une heure plus tard par défaut) et se modifie sur la carte.
5. Saisie intelligente par IA (facultative, désactivée par défaut) : dans « Réglages →
   Saisie intelligente par IA », mettez « Mode de saisie » sur « Saisie intelligente
   par IA », saisissez l’adresse, la clé d’API et le modèle (n’importe quel service
   compatible OpenAI), enregistrez et testez éventuellement avec « Test de connexion ».
   Ensuite, le + ouvre une feuille « Saisie intelligente » qui **démarre
   l’enregistrement aussitôt** (une onde bouge sous le bouton) : touchez le bouton
   rond pour arrêter. Sous la zone de texte, quatre entrées : **depuis une photo,
   prendre une photo, depuis un fichier, coller un lien**. La dernière n’est pas un
   simple collage : si le presse-papiers contient une adresse web, l’application
   **télécharge cette page et en extrait le texte** pour travailler dessus (une URL
   nue ne ferait que faire deviner le modèle). Vous pouvez aussi taper ;
   le contenu d’un fichier texte est ajouté automatiquement au texte.
   **Il n’y a aucun bouton à presser** : dès que vous arrêtez de parler ou d’écrire
   un instant, le contenu part tout seul vers l’IA. La page de vérification apparaît
   ensuite : parcourez-les, modifiez-les, décochez ce que vous ne voulez pas, et seul
   « Ajouter N éléments » les écrit dans votre liste. L’IA juge aussi l’importance :
   priorité, besoin ou non d’un rappel fort (plein écran), et combien de temps avant
   vous prévenir (« deux heures avant l’avion » donne 120 minutes). Tout est affiché
   sur la page de vérification et se corrige d’un geste.
6. L’adresse et la clé restent sur ce téléphone et ne se synchronisent pas avec votre
   cloud : sur un autre appareil, saisissez-les à nouveau. La voix préfère la
   reconnaissance sur l’appareil (l’interface indique « Reconnaissance sur l’appareil,
   sans réseau ») ; si seul le reconnaisseur du système est disponible, l’audio peut
   passer par ce service, et l’interface le dit.

2. Terminer, modifier, supprimer
1. Mobile : touchez le cercle à gauche de la carte pour terminer ; touchez le corps pour
   modifier.
2. Bureau : la case arrondie à droite termine la tâche ; au survol apparaissent les
   boutons modifier et supprimer. Les éléments terminés sont barrés et plus pâles.
3. La suppression est définitive, mais les tâches terminées restent dans « Terminées ».

3. Listes
1. Créez une nouvelle liste dans « Réglages → Tâches » ; sur le bureau, « Nouveau » en
   haut à droite de la page des listes.
2. Chaque tâche appartient à une liste et le nom de la liste se synchronise avec la
   tâche vers l’autre côté.
3. Ordre dans « Aujourd’hui » : en retard → aujourd’hui → trois prochains jours. Ordre
   dans « Listes » : en retard → sept derniers jours → le reste.

4. Rappels
1. À l’édition d’une tâche, choisissez le délai dans le menu « Rappel » (à l’heure /
   5 min avant / 1 h avant…) ; vous pouvez aussi écrire n’importe quel nombre de
   minutes à droite puis toucher « Ajouter ». Une tâche peut avoir plusieurs rappels.
2. Un rappel important allume l’écran et occupe tout l’écran.
3. Les rappels reposent sur les alarmes du système : ils sonnent même si l’application
   est fermée, sauf si le système refuse l’autorisation « Alarmes et rappels ».
4. Sur certains ROM chinois, il faut aussi autoriser le démarrage automatique, lever la
   restriction de batterie et épingler l’application dans les applications récentes.
   Réglages → Autorisations affiche l’état réel des neuf autorisations et Réglages →
   Notifications contient « Envoyer une notification de test » pour vérifier sur place.

5. Synchronisation
1. Réglages → Synchronisation : nom de l’appareil, clé de synchronisation, puis
   l’URL du serveur, le compte et le mot de passe de l’application.
2. L’autre côté a besoin de la **même clé de synchronisation**. Les données sont
   chiffrées avant de quitter l’appareil : le fournisseur du cloud ne peut pas les lire.
3. Rythme : les modifications locales sont poussées en 1,5 s environ ; l’autre côté les
   récupère en une minute au plus. En cas de limitation du cloud (un 503, par exemple),
   la synchronisation se met en pause et recommence plus tard.
4. Le nom de chaque appareil est une ligne de « Appareils synchronisés » ; supprimer
   cette ligne ne révoque pas la clé.

6. Apparence
1. Réglages → Thème : clair / sombre / suivre le système. Choisir clair ou sombre
   arrête de suivre le système ; le choix est mémorisé.
2. Réglages → Arrondi : curseur 8–32, valeur par défaut 8 ; « Réinitialiser les angles »
   ramène à 8.

7. Widget d’écran d’accueil (Android)
1. Appui long sur l’écran d’accueil → widgets → RemindSync ; 1×4 et 4×2 sont
   disponibles.
2. Le 1×4 montre la prochaine échéance ; le 4×2 est une liste arrondie avec jusqu’à
   deux retards récents puis les tâches du jour par heure, cinq lignes maximum. Ses
   coins se règlent de 8 à 24 px.
3. Le widget se rafraîchit quand les données changent, et au moins toutes les 30 minutes.

8. Sauvegarde et migration
1. Dans « Réglages → Sauvegarde et restauration » → « Exporter .ics », vous pouvez
   exporter les tâches datées dans un fichier de calendrier standard ; pour importer, choisissez un fichier .ics.
2. Pour changer d’appareil, saisissez la même clé et synchronisez une fois : c’est
   plus simple qu’un import/export.

9. Questions fréquentes
1. Un rappel a deux ou trois minutes de retard : le système n’a pas accordé
   l’autorisation « Alarmes et rappels », et les alarmes inexactes sont groupées.
2. Les deux côtés affichent « synchronisé » mais rien n’apparaît : vérifiez que les
   deux utilisent la **même clé de synchronisation** et que les dossiers pointent
   vers dav/remindsync.
3. Le widget affiche « ouvrez RemindSync une fois » : l’instantané n’est pas encore
   écrit ; ouvrez l’application quelques secondes.
4. Une liste s’affiche « Boîte de réception » : l’autre côté n’a synchronisé que
   l’identifiant interne ; le nom reviendra tout seul une fois complété.
""";

const String manualDe = r"""
RemindSync Benutzerhandbuch
Gilt für: Handy 1.8.x / Desktop 1.3.x
Letzte Aktualisierung: 2026-10-22
Dieses Handbuch beschreibt alle Funktionen beider Seiten; mit „Handy“ oder „Desktop“ markierte Schritte gibt es nur auf der jeweiligen Seite.

1. Aufgabe hinzufügen
1. Handy: Tippe unten rechts auf ＋ und tippe einen Satz in das Eingabefeld, um ihn zu
   speichern.
   Uhrzeit und Erinnerung werden nur aus chinesischen Sätzen automatisch erkannt; in
   den anderen Sprachen stellst du die Uhrzeit im Feld „Uhrzeit“ ein. (Ein Satz wie
   „明天下午三点提醒我交方案“ wird sehr wohl erkannt – mit Uhrzeit, Erinnerung und Titel.)
2. Die Werkzeuge unter dem Eingabefeld verfeinern das: Liste, Erinnerung, Wiederholung,
   Uhrzeit und ausführlicher Editor.
3. Desktop: das ＋ in der Kopfleiste oder die Tastenkombination Strg+Umschalt+K für das
   Schnell-Hinzufügen.
4. Aus der Zwischenablage: Kopiere einen Text (zum Beispiel „heute Abend um acht hole
   ich das Paket ab“) und beim Zurückkommen in die App fragt die App, ob daraus eine
   Aufgabe werden soll. Wenn du den Barrierefreiheitsdienst unter Einstellungen →
   Berechtigungen aktivierst, erscheint auch beim Kopieren in anderen Apps eine
   Schnellkarte. Die erste Zeile wird zum Titel, der Rest zur Notiz; eine Uhrzeit ist
   nicht nötig (standardmäßig in einer Stunde) und lässt sich auf der Karte ändern.
5. Intelligente KI-Erfassung (optional, standardmäßig aus): unter „Einstellungen →
   Intelligente KI-Erfassung“ stelle „Art der Eingabe“ auf „Intelligente KI-Erfassung“,
   trage Adresse, API-Schlüssel und Modell ein (jeder OpenAI-kompatible Dienst geht),
   speichere und teste optional mit „Verbindung testen“. Danach öffnet das + ein Blatt
   „Intelligente Erfassung“, das **sofort mit der Aufnahme beginnt** (unter dem
   Button bewegt sich eine Welle): Tippe auf den runden Knopf, um zu stoppen. Unter
   dem Textfeld liegen vier Eingänge: **aus einem Foto, Foto aufnehmen, aus einer
   Datei, Link einfügen**. Das Letzte ist kein bloßes Einfügen: steckt eine Webadresse
   in der Zwischenablage, **lädt die App diese Seite herunter und zieht den Text
   heraus**, um damit zu arbeiten (eine nackte URL ließe das Modell nur raten).
   Du kannst auch einfach tippen; der Inhalt einer Textdatei
   landet automatisch im Text. **Es gibt keinen Knopf zu drücken**: sobald du mit
   Sprechen oder Tippen kurz aufhörst, teilt die KI den Inhalt in Einträge und es
   erscheint eine Prüfseite: geh sie durch, bearbeite sie, wähle ab, was du nicht
   willst, und erst „N Einträge hinzufügen“ schreibt sie in deine Liste. Die KI
   beurteilt auch die Wichtigkeit: Priorität, ob eine starke Erinnerung (Vollbild)
   nötig ist und wie früh sie dich warnt („zwei Stunden vor dem Flug“ ergibt 120
   Minuten). Alles steht auf der Prüfseite und lässt sich mit einem Tipp ändern.
6. Adresse und Schlüssel bleiben auf diesem Handy und werden nie in deine Cloud
   synchronisiert; auf einem anderen Gerät trägst du sie erneut ein. Die Stimme nutzt
   bevorzugt die Erkennung auf dem Gerät (die Oberfläche zeigt „Erkennung auf dem
   Gerät, ohne Netzwerk“); ist nur die Systemerkennung verfügbar, kann das Audio über
   diesen Dienst laufen, und die Oberfläche sagt das.

2. Erledigen, bearbeiten, löschen
1. Handy: Tippe links auf den Kreis der Karte, um sie zu erledigen; tippe auf den Text,
   um sie zu bearbeiten.
2. Desktop: Das runde Häkchen rechts erledigt die Aufgabe; beim Überfahren erscheinen
   die Schaltflächen Bearbeiten und Löschen. Erledigte Einträge sind durchgestrichen
   und blasser.
3. Löschen lässt sich nicht rückgängig machen, erledigte Aufgaben bleiben aber unter
   „Erledigt“ auffindbar.

3. Listen
1. Unter „Einstellungen → Aufgaben“ legst du eine neue Liste an; am Desktop oben
   rechts auf der Listen-Seite „Neu“.
2. Jede Aufgabe gehört zu einer Liste, und der Listenname wird mit der Aufgabe auf die
   andere Seite synchronisiert.
3. Reihenfolge unter „Heute“: überfällig → heute → nächste drei Tage. Reihenfolge unter
   den Listen: überfällig → letzte sieben Tage → der Rest.

4. Erinnerungen
1. Beim Bearbeiten einer Aufgabe im Auswahlfeld „Erinnerung“ den Vorlauf wählen
   (pünktlich / 5 Min. vorher / 1 Stunde vorher…); du kannst rechts auch beliebige
   Minuten eintragen und „Hinzufügen“ tippen. Eine Aufgabe kann mehrere Erinnerungen
   haben.
2. Eine starke Erinnerung schaltet den Bildschirm ein und nimmt ihn ganz ein.
3. Erinnerungen laufen über Systemalarme und klingeln daher auch, wenn die App
   beendet wurde – außer das System verweigert die Berechtigung „Wecker & Erinnerungen“.
4. Auf manchen chinesischen ROMs brauchst du zusätzlich Autostart, eine uneingeschränkte
   Akkufreigabe und das Anheften der App in den letzten Apps. Einstellungen →
   Berechtigungen zeigt den aktuellen Stand aller neun Berechtigungen, und
   Einstellungen → Benachrichtigungen enthält „Testbenachrichtigung senden“ zur direkten
   Prüfung.

5. Synchronisierung
1. Einstellungen → Sync: Gerätenamen, Synchronisierungsschlüssel und danach die
   Server-URL, das Konto und das App-Passwort eintragen.
2. Die andere Seite braucht denselben **Synchronisierungsschlüssel**. Die Daten werden
   vor dem Verlassen des Geräts verschlüsselt, sodass der Cloud-Anbieter sie nicht
   lesen kann.
3. Tempo: Lokale Änderungen werden in etwa 1,5 s übertragen, die Gegenseite holt sie
   innerhalb einer Minute. Bei Drosselung des Cloud-Anbieters (etwa 503) pausiert die
   Synchronisierung und versucht es später erneut.
4. Der Name jedes Geräts ist eine Zeile unter „Teilnehmende Geräte“; das Löschen des
   Eintrags widerruft den Schlüssel nicht.

6. Erscheinungsbild
1. Einstellungen → Design: hell / dunkel / Systemeinstellung. Hell oder dunkel hält
   sich nicht mehr an das System; die Wahl wird gemerkt.
2. Einstellungen → Ecken: Regler 8–32, Standardwert 8; „Ecken zurücksetzen“ bringt es
   auf 8.

7. Startbildschirm-Widget (Android)
1. Startbildschirm gedrückt halten → Widgets → RemindSync; 1×4 und 4×2 stehen zur
   Auswahl.
2. 1×4 zeigt den nächsten Termin; 4×2 ist eine abgerundete Liste mit bis zu zwei
   aktuellen Überfälligen und den heutigen Aufgaben nach Uhrzeit, höchstens fünf
   Zeilen. Die Ecken lassen sich zwischen 8 und 24 px einstellen.
3. Das Widget aktualisiert sich bei Datenänderungen und mindestens alle 30 Minuten.

8. Sicherung und Umzug
1. Unter „Einstellungen → Sichern und Wiederherstellen“ → „.ics exportieren“ kannst du
   Aufgaben mit Fälligkeit als Standard-Kalenderdatei speichern; zum Importieren wählst du eine .ics-Datei.
2. Beim Wechsel des Geräts genügt es, denselben Sync-Schlüssel einzutragen und einmal
   zu synchronisieren – das ist einfacher als Import und Export.

9. Häufige Fragen
1. Eine Erinnerung kommt zwei bis drei Minuten zu spät: Das System hat „Wecker &
   Erinnerungen“ nicht erteilt, ungenaue Alarme werden deshalb gesammelt abgefeuert.
2. Beide Seiten zeigen „synchronisiert“, aber nichts ist zu sehen: Prüfe, ob beide
   Seiten denselben **Synchronisierungsschlüssel** verwenden und ob die Cloud-Ordner
   beide auf dav/remindsync zeigen.
3. Das Widget verlangt „RemindSync einmal öffnen“: Der Schnappschuss wurde noch nicht
   geschrieben – die App ein paar Sekunden öffnen genügt.
4. Ein Listenname erscheint als „Posteingang“: Die andere Seite hat nur die interne ID
   übertragen; sobald der Name ergänzt ist, stimmt er wieder.
""";

// ───────────────────────────── 隐私说明 ─────────────────────────────

const String privacyJa = r"""
RemindSync プライバシー説明
対象バージョン：スマホ 1.85.x / デスクトップ 1.3.x
最終更新：2026-11-12

一言で：本アプリにサーバーはなく、あなたのタスクはどの第三者も経由しません。

1. データはどこに保存されるか
   - タスク、リスト、設定は、このアプリのプライベートディレクトリ（ローカル DB と
     システム設定）に保存されます。
   - アプリを削除すればこれらのデータも消えます。クラウド側の控えはありません。
   - ライセンス（激活码）は端末上でオフライン検証します。ネットワークにはつながらず、
     端末情報も送らず、激活数も数えません。追跡できる痕跡は残りません。

2. 同期時に端末から出るもの
   - データを受け取るのは、あなたが指定したクラウド（例：Nutstore）だけです。
   - アップロード内容は端末を出る前に同期キーで暗号化されます。クラウド事業者が
     見えるのはランダムなバイト列だけで、タスクのタイトル・メモ・リスト名は見えません。
   - 同期キーはあなたが入力した端末にだけ保存されます。当方は保管せず、復元も
     できません。キーを忘れた場合は、同期済みのデータを失うことになります。キーを
     知っている古い端末から再生成するしかありません。

3. 音声認識は誰が扱うか
   - 録音は Android に組み込まれた音声認識サービスが担当します。アプリ自身が
     音声をアップロードしたり、録音を保存したりすることはありません。
   - 端末がオンデvice（オフライン）認識に対応している場合は音声が端末外に出ず、
     画面には「端末内で認識（通信なし）」と表示されます。
   - システム認識しか使えない場合、音声がそのシステムサービス側で扱われる可能性があります。
     この段階はシステムとその事業者が決めることであり、本アプリが管理するものでは
     ありません。画面にはその旨が表示され、联网を「オフライン」と称することはありません。
   - **端末の音声認識がまったく使えない場合**（認識エンジンが入っていない端末が
     少なくありません）、アプリ自身が録音し、設定した AI の接続先
     （`/audio/transcriptions`）へ送って文字にします。音声はこの端末からその
     アドレスへ送られるだけで、作者は触れません。文字になった時点で一時ファイルは
     削除され、録音は残りません。
   - 認識された文字は入力欄に表示され、使うかどうかはあなたの判断です。

4. AI スマート入力が送信するもの
   - 任意の機能で、既定では無効です。設定 → AI スマート入力 で你自己にエンドポイント、
     API キー、モデル名を入力します（OpenAI 互換プロトコルのサービスなら何でも可）。
   - 話すのをやめるか、入力を止めて少し経つと、認識されたテキストと、あなたが選んだ
     画像・ファイルは**端末から入力したアドレスへ直接送られます**（「リストに変換」という
     ボタンはなく、自動で送られます）。当方にサーバーはなく、その内容を
     扱うことも、あなたのキーを見ることもありません。
   - API キーとエンドポイントはこの端末にだけ保存され、**クラウドには同期されません**。
     端末を替えるときはもう一度入力してください。
   - 返ってきた内容は**そのままタスクに入りません**。先に確認画面が出て、項目ごとに
     見て、書き換えて、不要なものは外してから、確定した分だけが登録されます。
   - ファイルはシステムのファイル選択で選ぶため、ストレージ権限は不要です。
     アプリが読めるのはあなたが選んだ 1 つだけです。
   - 「リンク貼付」だけは別です：クリップボードが URL なら、アプリが**先にその
     ページをダウンロード**し、スクリプト・スタイル・タグを除いた本文を取り出して、
     設定した接続先へ送ります。この段階ではサイトへ直接アクセスするため、サイト側に
     あなたの IP が見えます。取り出した内容は、その後は設定した接続先にだけ送られます。
     読めないときはその旨を表示し、URL の文字列だけをモデルに渡して推測させることは
     しません。

5. 利用データを採取するか
   - しません。計測コードも、クラッシュ報告も、広告 SDK もありません。
   - ネットワークを使うのは利用中のあなただけ：同期と、上で説明した 2 つの任意機能
     （音声認識、AI 解析）です。

6. 権限は何に使うか
   - 通知 / アラームとリマインダー：設定した時刻に思い出させます。
   - 全画面通知：強いリマインダーのときに画面を点灯して表示します。
   - 起動時の自動起動（任意）：再起動後に未発動のリマインダーを補完します。
   - マイク（任意）：AI スマート入力で録音するときだけ要求します。拒否しても
     他の機能には影響しません。
   - アクセシビリティサービス（任意）：設定 → 権限 で有効にした場合のみ。あなたが
     「コピー」した時のテキストだけを使い、タスクの候補を提案します。他のアプリの
     入力欄は読みません。
   - クリップボード：アプリが前面に戻ったときに一度だけ読み、前回と内容が変わった
     ときだけ尋ねます。追加 をタップしたときだけ保存し、送信することはありません。

7. あなたの管理権
   - いつでも同期の解除、同期キーの消去、タスクの .ics 書き出しができます。
   - AI スマート入力はいつでも無効にできます：「追加方法」を「手動入力」に戻すか、
     エンドポイントとキーを消してください。
   - 端末の記録を削除しても、その一覧から消えるだけで鍵は取り消されません。
     本当に取り消すには同期キーを再生成してください（古い端末は新しいデータを
     復号できなくなります）。
""";

const String privacyEs = r"""
Privacidad de RemindSync
Versiones aplicables: móvil 1.85.x / escritorio 1.3.x
Última actualización: 2026-11-12

En una frase: esta aplicación no tiene servidor y tus tareas nunca pasan por un tercero.

1. Dónde se guardan los datos
   - Las tareas, las listas y los ajustes viven en la carpeta privada de la aplicación
     en tu dispositivo (base de datos local y preferencias del sistema).
   - Al desinstalar la aplicación se borran esos datos; no hay copia en la nube.
   - La licencia (código de activación) se verifica sin conexión en tu dispositivo:
     sin red, sin subir información del dispositivo y sin contar activaciones. No
     queda ninguna huella rastreable.

2. Qué sale del dispositivo al sincronizar
   - Solo el servicio de nube que tú indiques (por ejemplo, Nutstore) recibe el archivo.
   - El contenido se cifra con la clave de sincronización antes de salir del
     dispositivo: el proveedor de la nube solo ve bytes aleatorios, nunca el título,
     la nota ni el nombre de la lista.
   - La clave de sincronización solo se guarda en los dispositivos que tú indiques.
     Nosotros no la conservamos ni podemos recuperarla; perderla equivale a perder los
     datos ya sincronizados, y la única forma de recuperarlos es regenerar la clave
     desde un dispositivo antiguo que aún la conozca.

3. Quién se encarga del reconocimiento de voz
   - La grabación la hace el servicio de voz integrado en Android. La aplicación no
     sube audio ni guarda grabaciones.
   - Si tu móvil admite el reconocimiento en el propio dispositivo (sin conexión), el
     audio no sale del teléfono y la interfaz indica «Reconocimiento en el
     dispositivo, sin red».
   - Si solo está disponible el reconocedor del sistema, el audio puede ser tratado
     por ese servicio: ese paso depende del sistema y de su proveedor, no de esta
     aplicación. La interfaz lo dice; nunca llama «sin conexión» a una conexión.
   - **Cuando el reconocimiento del sistema no se puede usar en absoluto** (muchos
     móviles no traen motor), la aplicación graba un audio y lo envía al endpoint de IA
     que configuraste (`/audio/transcriptions`) para convertirlo en texto. El audio va
     solo de este móvil a esa dirección; el autor no lo ve. El archivo temporal se
     borra en cuanto llega la transcripción, así que no queda ninguna grabación.
   - El texto reconocido aparece en el cuadro de texto y decides tú qué hacer con él.

4. Qué envía la captura inteligente con IA
   - Es una función opcional, desactivada por defecto: rellenas tú la dirección, la
     clave de API y el modelo en Ajustes → Captura inteligente con IA (vale cualquier
     servicio compatible con OpenAI).
   - En cuanto dejas de hablar o de escribir un momento, el texto reconocido y las
     imágenes o archivos que elegiste van **directamente del móvil a la dirección que
     escribiste** (no hay ningún botón «Convertir en una lista»: el envío es
     automático). El autor no tiene servidor, nunca toca ese contenido y nunca ve tu
     clave.
   - La clave de API y la dirección viven solo en este dispositivo y **nunca se
     sincronizan con tu nube**: en otro dispositivo tienes que escribirlas otra vez.
   - Lo que devuelve el servicio **no entra en la lista directamente**: primero sale
     una página de revisión, donde miras los elementos, los editas, desmarcas lo que
     no quieras y solo entonces se confirma.
   - Los archivos se eligen con el selector del sistema, así que no hace falta permiso
     de almacenamiento; la aplicación solo puede leer el que tú elegiste.
   - «Pegar un enlace» es distinto: si el portapapeles tiene una dirección web, la
     aplicación **descarga esa página primero**, quita scripts, estilos y etiquetas, y
     envía el texto al endpoint que configuraste. Ese paso contacta directamente con el
     sitio, así que el sitio ve tu IP; el contenido después va solo a tu endpoint.
     Cuando el enlace no se puede leer, lo dice, en vez de entregar una URL suelta al
     modelo para que adivine.

5. ¿Se recogen datos de uso?
   - No. Sin analíticas, sin informes de fallos y sin SDK de publicidad.
   - Solo hay conexión mientras tú usas la aplicación: la sincronización y las dos
     funciones opcionales de arriba (reconocimiento de voz y análisis con IA).

6. Para qué sirve cada permiso
   - Notificaciones / alarmas y recordatorios: avisarte a la hora que elijas.
   - Notificación a pantalla completa: que un recordatorio importante ocupe la
     pantalla.
   - Inicio automático (opcional): reprogramar al arrancar las alertas que aún no
     han saltado.
   - Micrófono (opcional): se pide solo mientras grabas en la captura inteligente con
     IA; rechazarlo no afecta a nada más.
   - Servicio de accesibilidad (opcional): solo actúa si lo activas en Ajustes →
     Permisos; toma únicamente el texto del evento «copiar» para sugerir una tarea y
     nunca lee campos de otras aplicaciones.
   - Portapapeles: se lee una vez al volver la aplicación al primer plano y solo
     pregunta si el contenido ha cambiado. Se guarda solo al tocar «Añadir» y nunca
     se envía.

7. Tu control
   - Puedes desconectar la sincronización, borrar la clave o exportar todas las tareas
     como .ics cuando quieras.
   - La captura inteligente con IA se puede apagar cuando quieras: vuelve «Cómo
     añadir» a «Entrada manual» o borra la dirección y la clave.
   - Quitar un dispositivo de la lista solo deja de mostrarlo; no revoca la clave.
     Para cortar de verdad, genera una clave nueva: los dispositivos antiguos ya no
     podrán descifrar los datos nuevos.
""";

const String privacyFr = r"""
Confidentialité de RemindSync
Versions concernées : mobile 1.85.x / bureau 1.3.x
Dernière mise à jour : 2026-11-12

En une phrase : cette application n’a pas de serveur et vos tâches ne passent jamais par un tiers.

1. Où sont stockées les données
   - Les tâches, les listes et les réglages restent dans le dossier privé de
     l’application sur votre appareil (base locale et préférences système).
   - Désinstaller l’application supprime ces données ; il n’y a pas de copie dans le
     cloud.
   - La licence (code d’activation) est vérifiée hors ligne sur votre appareil : pas
     de réseau, pas d’envoi d’informations sur l’appareil, pas de comptage des
     activations. Aucune trace traçable n’est laissée.

2. Ce qui quitte l’appareil lors d’une synchronisation
   - Seul le service de cloud que vous indiquez (par exemple Nutstore) reçoit le
     fichier.
   - Le contenu est chiffré avec la clé de synchronisation avant de quitter
     l’appareil : le fournisseur du cloud ne voit que des octets aléatoires, jamais le
     titre, la note ni le nom de la liste.
   - La clé de synchronisation n’est conservée que sur les appareils que vous
     indiquez. Nous ne la gardons pas et ne pouvons pas la restaurer ; l’oublier,
     c’est perdre les données déjà synchronisées, et la seule façon de les récupérer
     est de régénérer la clé depuis un ancien appareil qui la connaît encore.

3. Qui s’occupe de la reconnaissance vocale
   - L’enregistrement est assuré par le service vocal intégré à Android.
     L’application n’envoie aucun audio et ne conserve aucune prise de son.
   - Si votre téléphone prend en charge la reconnaissance sur l’appareil (hors ligne),
     l’audio ne quitte pas le téléphone et l’interface indique « Reconnaissance sur
     l’appareil, sans réseau ».
   - Si seul le reconnaisseur du système est disponible, l’audio peut être traité par
     ce service : cette étape dépend du système et de son fournisseur, pas de cette
     application. L’interface le dit ; elle ne présente jamais une connexion comme
     étant hors ligne.
   - **Quand la reconnaissance du système est totalement inutilisable** (beaucoup de
     téléphones n’ont pas de moteur), l’application enregistre elle-même un extrait et
     l’envoie au point d’accès IA que vous avez configuré (`/audio/transcriptions`)
     pour le convertir en texte. L’audio ne va que de ce téléphone à cette adresse ;
     l’auteur ne le voit jamais. Le fichier temporaire est supprimé dès que la
     transcription arrive : aucun enregistrement n’est conservé.
   - Le texte reconnu s’affiche dans la zone de saisie et vous décidez quoi en faire.

4. Ce que la saisie intelligente par IA envoie
   - C’est une fonction facultative, désactivée par défaut : vous renseignez vous-même
     l’adresse, la clé d’API et le modèle dans Réglages → Saisie intelligente par IA
     (tout service compatible OpenAI convient).
   - Dès que vous arrêtez de parler ou d’écrire un instant, le texte reconnu et les
     images ou fichiers que vous avez choisis vont **directement du téléphone vers
     l’adresse que vous avez saisie** (il n’y a pas de bouton « Transformer en
     liste », l’envoi est automatique). L’auteur n’a aucun serveur, ne voit jamais
     ce contenu et ne voit jamais votre clé.
   - La clé d’API et l’adresse restent sur cet appareil et **ne sont jamais
     synchronisées avec votre cloud** : sur un autre appareil, il faut les saisir à
     nouveau.
   - Ce que renvoie le service **n’entre pas directement dans la liste** : un écran de
     vérification s’affiche d’abord, où vous parcourez les éléments, les modifiez,
     décochez ce que vous ne voulez pas, et ne validez qu’ensuite.
   - Les fichiers se choisissent via le sélecteur du système : aucune autorisation de
     stockage n’est nécessaire, et l’application ne peut lire que celui que vous avez
     choisi.
   - « Coller un lien » est différent : si le presse-papiers contient une adresse web,
     l’application **télécharge d’abord cette page**, retire les scripts, les styles et
     les balises, puis envoie le texte au point d’accès que vous avez configuré. Cette
     étape contacte directement le site, qui voit donc votre IP ; le contenu part
     ensuite uniquement vers votre point d’accès. Si le lien est illisible,
     l’application le dit, au lieu de donner une URL brute au modèle pour qu’il devine.

5. Recueillons-nous des données d’usage
   - Non. Pas de mesure d’audience, pas de rapport d’incident, pas de SDK publicitaire.
   - Le réseau n’est utilisé que par vous : la synchronisation et les deux fonctions
     facultatives ci-dessus (reconnaissance vocale, analyse par IA).

6. À quoi servent les autorisations
   - Notifications / alarmes et rappels : vous prévenir à l’heure choisie.
   - Notification plein écran : un rappel important peut prendre tout l’écran.
   - Démarrage automatique (facultatif) : reprogrammer au démarrage les alertes non
     encore déclenchées.
   - Microphone (facultatif) : demandé uniquement pendant l’enregistrement dans la
     saisie intelligente par IA ; le refuser n’affecte rien d’autre.
   - Service d’accessibilité (facultatif) : actif seulement si vous l’activez dans
     Réglages → Autorisations ; il ne récupère que le texte de l’événement « copier »
     pour proposer une tâche et ne lit jamais les champs des autres applications.
   - Presse-papiers : lu une seule fois quand l’application revient au premier plan,
     et la question n’est posée que si le contenu a changé. Enregistré uniquement
     quand vous touchez « Ajouter », jamais envoyé.

7. Votre contrôle
   - Vous pouvez à tout moment déconnecter la synchronisation, effacer la clé ou
     exporter les tâches en .ics.
   - La saisie intelligente par IA se désactive quand vous voulez : remettez « Mode
     de saisie » sur « Saisie manuelle », ou effacez l’adresse et la clé.
   - Retirer un appareil de la liste ne fait que le retirer de l’affichage ; cela ne
     révoque pas la clé. Pour vraiment le couper, générez une nouvelle clé : les
     anciens appareils ne pourront plus déchiffrer les nouvelles données.
""";

const String privacyDe = r"""
RemindSync Datenschutzerklärung
Gilt für: Handy 1.85.x / Desktop 1.3.x
Letzte Aktualisierung: 2026-11-09

In einem Satz: Diese App hat keinen Server, und deine Aufgaben laufen nie über einen Dritten.

1. Wo die Daten gespeichert sind
   - Aufgaben, Listen und Einstellungen liegen im privaten Ordner der App auf deinem
     Gerät (lokale Datenbank und Systemeinstellungen).
   - Wenn du die App deinstallierst, sind diese Daten gelöscht; es gibt keine Kopie
     in der Cloud.
   - Die Lizenz (Aktivierungscode) wird offline auf deinem Gerät geprüft: kein
     Netzwerk, keine Geräteinformationen werden hochgeladen, und die Zahl der
     Aktivierungen wird nicht gezählt. Es bleibt keine nachverfolgbare Spur.

2. Was das Gerät bei der Synchronisierung verlässt
   - Nur der von dir eingetragene Cloud-Dienst (zum Beispiel Nutstore) erhält die
     Datei.
   - Der Inhalt wird vor dem Verlassen des Geräts mit dem Synchronisierungsschlüssel
     verschlüsselt: Der Cloud-Anbieter sieht nur zufällige Bytes, niemals Titel,
     Notiz oder Listenname.
   - Der Synchronisierungsschlüssel liegt nur auf den Geräten, die du selbst
     einträgst. Wir speichern ihn nicht und können ihn auch nicht wiederherstellen;
     ihn zu verlieren heißt, die synchronisierten Daten zu verlieren. Der einzige Weg
     zurück ist, den Schlüssel auf einem älteren Gerät neu zu erzeugen, das ihn noch
     kennt.

3. Wer kümmert sich um die Spracherkennung
   - Die Aufnahme übernimmt der in Android eingebaute Sprachdienst. Die App selbst
     lädt kein Audio hoch und speichert keine Aufnahme.
   - Kann dein Gerät die Erkennung auf dem Gerät erledigen (offline), verlässt das
     Audio das Handy nicht, und die Oberfläche zeigt „Erkennung auf dem Gerät, ohne
     Netzwerk“.
   - Ist nur die Systemerkennung verfügbar, kann das Audio von diesem Systemdienst
     verarbeitet werden – dieser Schritt liegt beim System und seinem Anbieter, nicht
     bei dieser App. Die Oberfläche sagt das; sie nennt einen Netzzugriff nie „offline“.
   - **Wenn die Systemerkennung überhaupt nicht nutzbar ist** (viele Handys bringen
     keine Engine mit), nimmt die App selbst eine Aufnahme auf und schickt sie an den
     von dir eingerichteten KI-Endpunkt (`/audio/transcriptions`), um sie in Text
     umzuwandeln. Das Audio geht nur von diesem Handy an diese Adresse; der Autor sieht
     es nie. Die temporäre Datei wird gelöscht, sobald die Transkription da ist – es
     bleibt keine Aufnahme zurück.
   - Der erkannte Text erscheint im Textfeld, und du entscheidest, was damit
     geschieht.

4. Was die intelligente KI-Erfassung sendet
   - Das ist eine optionale Funktion, standardmäßig aus: Adresse, API-Schlüssel und
     Modell trägst du selbst unter Einstellungen → Intelligente KI-Erfassung ein
     (jeder OpenAI-kompatible Dienst geht).
   - Sobald du mit Sprechen oder Tippen kurz aufhörst, gehen der erkannte Text und die
     von dir gewählten Bilder oder Dateien **direkt vom Handy an die von dir
     eingetragene Adresse** (einen Knopf „In eine Liste umwandeln“ gibt es nicht, das
     geht automatisch). Der Autor betreibt keinen Server, sieht diese Inhalte nie und
     sieht deinen Schlüssel nie.
   - API-Schlüssel und Adresse liegen nur auf diesem Gerät und werden **nie in deine
     Cloud synchronisiert**: auf einem neuen Gerät trägst du sie erneut ein.
   - Was der Dienst zurückgibt, kommt **nicht direkt in die Liste**: zuerst kommt eine
     Prüfseite, auf der du die Einträge durchgehst, bearbeitest, abwählst, was du
     nicht willst, und erst dann bestätigst.
   - Dateien werden über die Dateiauswahl des Systems gewählt, dafür braucht es keine
     Speicherberechtigung; die App kann nur die eine von dir gewählte Datei lesen.
   - „Link einfügen“ ist etwas anderes: Steckt eine Webadresse in der Zwischenablage,
     **lädt die App zuerst diese Seite herunter**, entfernt Skripte, Styles und Tags
     und schickt den Text an den von dir eingerichteten Endpunkt. Dieser Schritt
     kontaktiert die Seite direkt, sie sieht also deine IP; der Inhalt geht danach nur
     an deinen Endpunkt. Lässt sich der Link nicht lesen, sagt die App das – statt dem
     Modell eine nackte URL zum Raten zu geben.

5. Werden Nutzungsdaten erhoben
   - Nein. Kein Tracking, keine Absturzberichte, kein Werbe-SDK.
   - Netzwerk nutzt nur du selbst: die Synchronisierung und die beiden optionalen
     Funktionen oben (Spracherkennung, KI-Auswertung).

6. Wofür die Berechtigungen da sind
   - Benachrichtigungen / Wecker und Erinnerungen: dich an die gewählte Zeit zu
     erinnern.
   - Vollbild-Benachrichtigung: eine starke Erinnerung kann den Bildschirm
     übernehmen.
   - Autostart (optional): nach dem Neustart Erinnerungen nachtragen, die noch nicht
     ausgelöst wurden.
   - Mikrofon (optional): wird nur beim Aufnehmen in der intelligenten KI-Erfassung
     angefragt; ein Nein beeinträchtigt nichts anderes.
   - Barrierefreiheitsdienst (optional): wirkt nur, wenn du ihn unter Einstellungen →
     Berechtigungen aktivierst; er nimmt ausschließlich den Text aus dem
     „Kopieren“-Ereignis, um eine Aufgabe vorzuschlagen, und liest nie Eingabefelder
     anderer Apps.
   - Zwischenablage: wird einmal gelesen, wenn die App in den Vordergrund kommt, und
     fragt nur, wenn sich der Inhalt geändert hat. Gespeichert wird nur, wenn du auf
     „Hinzufügen“ tippst; gesendet wird nie.

7. Deine Kontrolle
   - Du kannst jederzeit die Synchronisierung trennen, den Schlüssel löschen oder alle
     Aufgaben als .ics exportieren.
   - Die intelligente KI-Erfassung lässt sich jederzeit abschalten: Stelle „Art der
     Eingabe“ wieder auf „Manuelle Eingabe“ oder lösche Adresse und Schlüssel.
   - Ein Gerät aus der Liste zu entfernen lässt es nur verschwinden; der Schlüssel
     wird dadurch nicht widerrufen. Um es wirklich abzuschneiden, erzeuge einen neuen
     Synchronisierungsschlüssel – ältere Geräte können die neuen Daten dann nicht
     mehr entschlüsseln.
""";

// ───────────────────────── 免责声明与授权 ─────────────────────────

const String termsJa = r"""
RemindSync 免責事項とライセンス
対象バージョン：スマホ 1.85.x / デスクトップ 1.3.x
最終更新：2026-11-09

一言で：これは独立開発者の作品で、コードはオープンソース、ライセンスはアプリ内に同梱されています。

1. 著作権とライセンス
   - 本プロジェクトのソースコードは GNU Affero General Public License v3.0（AGPL-3.0）で
     公開されています。LICENSE と LICENSE.zh.md はリポジトリにあります。
   - AGPL-3.0 は自由に使って、改造して、再配布することを許します（商用も含む）。
     改造版をネットワークサービスとして提供する場合は、その改造版のソースコードを
     公開しなければなりません。
   - ソースを閉じたまま商用で使う場合、または改造後のコードを公開したくない
     場合は、商用ライセンスを別途購入してください。商用ライセンスは AGPL-3.0 と
     並行する別の契約であり、元のライセンス自体を変えるものではありません。
   - 「RemindSync」の名称、アイコン、インターフェースデザインの著作権は作者に
     あります。引用・スクリーンショット・再配布のときは、出典とライセンス表示を
     残してください。

2. ライセンス（激活码）の説明
   - ライセンスが授権するのは本ソフトウェアの「使用権」であり、ソースコードの著作権を
     移すものでも、所有権を移すものでもありません。
   - 激活码は端末上でオフライン検証します。ネットワークにはつながらず、端末情報も
     送らず、激活数も数えません。「サーバーが止まったら使えない」こともありません。
   - 買い切り方式で、購読ではありません。同じライセンスを自分の複数端末で使えます。
   - 返金は購入平台（Afdian）の規則に沿って対応します。購入前に端末と必要な機能が
     合っているか確認してください。
   - ライセンスはアカウントではありません。クラウドサービスを提供せず、データも
     保管しません。

3. データ、バックアップ，不可抗力
   - データはあなたの端末に保存され、同期時は自分のクラウドアカウントで暗号化ファイル
     をアップロードします。作者にサーバーはないため、あなたのデータを閲覧・バックアップ・
     復元・回収することはできません。
   - 同期キーを忘れると、同期済みのデータを失います。12 語のリカバリーフレーズを
     控えておき、定期的に .ics 書き出しでバックアップを取ってください。
   - 作者はデータの損失について赔偿责任を負いません。

4. 备案と責任の範囲
   - 本アプリはサーバーを運営せず、一般向けのインターネット情報を提供しません。
     インストールパッケージは备案済みの第三者プラットフォーム経由で配布されるため、
     作者が負う ICP 备案（記録番号）・App 备案 の義務はありません。
   - あなたが記入した WebDAV アドレスはあなた自身のサービスです。中国域内のホストとドメインを
     使う場合、ICP 备案などの合规義務は運営者であるあなた自身が負うもので、作者とは
     無関係です。
   - 第三者サービス（クラウド、システム通知、音声認識など）の挙動と可用性は
     そのサービス自身の責任です。

5. 免責
   - 本ソフトウェアは「現状のまま」提供されます。法律が許す最大の範囲において、
     作者は本ソフトウェアの使用または使用不能に起因する直接的・間接的・付随的・
     結果的損失について責任を負いません。
   - ソフトウェアが完全に誤りなく、中断しない、特定の用途に適するとの保証は
     しません。重要なデータは自分でバックアップしてください。
   - 作者は独立開発者で、機能とバージョンは公式リリースページ为准です。

6. フィードバックと更新
   - 質問・提案・脆弱性の報告はリポジトリの Issues へ。ソースコード、ライセンス、
     変更履歴はリポジトリのトップページにあります。
""";

const String termsEs = r"""
Términos y licencia de RemindSync
Versiones aplicables: móvil 1.85.x / escritorio 1.3.x
Última actualización: 2026-11-09

En una frase: es la obra de un desarrollador independiente. El código es de código abierto y la licencia va incluida en la aplicación.

1. Copyright y licencia
   - El código fuente de este proyecto se publica bajo la Licencia Pública General
     Affero de GNU v3.0 (AGPL-3.0); el repositorio incluye LICENSE y LICENSE.zh.md.
   - AGPL-3.0 te permite usar, modificar y redistribuir el software, incluso con fines
     comerciales. Si ofreces una versión modificada como servicio en red, debes publicar
     el código fuente de esa versión modificada.
   - Para un uso comercial de código cerrado, o si no quieres publicar tus cambios,
     hace falta una licencia comercial aparte. Esa licencia comercial es un contrato
     paralelo a AGPL-3.0 y no cambia la licencia original.
   - El nombre «RemindSync», el icono y el diseño de la interfaz pertenecen al autor.
     Al citar, capturar o redistribuir, conserva la atribución y el aviso de licencia.

2. El código de licencia
   - La licencia concede el derecho de usar este software. No transfiere la autoría del
     código ni ninguna propiedad.
   - El código se verifica sin conexión en tu dispositivo: sin peticiones de red, sin
     identificador del dispositivo, sin recuento de activaciones y sin nada que pueda
     dejar de funcionar si un servidor se cae.
   - Compra única, no suscripción. El mismo código sirve en tus propios dispositivos.
   - Las devoluciones y el posventa siguen las reglas de la plataforma de compra
     (Afdian). Comprueba el dispositivo y las funciones que necesitas antes de comprar.
   - Una licencia no es una cuenta: no ofrece ningún servicio en la nube ni guarda
     nada por ti.

3. Datos, copias de seguridad y fuerza mayor
   - Tus datos se quedan en tu dispositivo; al sincronizar se suben archivos cifrados
     a tu propia cuenta de nube. El autor no tiene servidor y por eso no puede ver,
     respaldar, restaurar ni recuperar tus datos.
   - Perder la clave de sincronización significa perder los datos ya sincronizados.
     Apunta la frase de recuperación de 12 palabras y exporta de vez en cuando una
     copia en .ics.
   - El autor no responde por la pérdida de datos.

4. Registro y límites de responsabilidad
   - La aplicación no opera servidores ni ofrece servicios de información para el
     público en internet; el instalador se distribuye a través de plataformas de
     terceros ya registradas, así que el autor no tiene obligaciones de registro ICP
     ni de registro de la app.
   - La dirección WebDAV que escribas es tu propio servicio. Si usas un host y un
     dominio de China continental, las obligaciones de registro y cumplimiento te
     corresponden a ti como titular, no al autor.
   - Los servicios de terceros (tu nube, las notificaciones del sistema, el
     reconocimiento de voz) responden por su propio comportamiento y disponibilidad.

5. Descargo de responsabilidad
   - El software se ofrece «tal cual». En la máxima medida permitida por la ley, el
     autor no responde de ninguna pérdida directa, indirecta, fortuita o consecuente
     derivada del uso o de la imposibilidad de usar el software.
   - No se garantiza que el software esté libre de errores, que nunca se interrumpa ni
     que sirva para un fin determinado. Haz tus propias copias de lo importante.
   - El autor es un desarrollador independiente; las funciones y las versiones son las
     de la página oficial de lanzamientos.

6. Comentarios y actualizaciones
   - Preguntas, ideas e informes de vulnerabilidades van a los issues del repositorio.
     El código fuente, la licencia y el registro de cambios están en la portada del
     repositorio.
""";

const String termsFr = r"""
Conditions et licence de RemindSync
Versions concernées : mobile 1.85.x / bureau 1.3.x
Dernière mise à jour : 2026-11-09

En une phrase : c’est l’œuvre d’un développeur indépendant. Le code est open source et la licence est fournie dans l’application.

1. Copyright et licence
   - Le code source de ce projet est publié sous la Licence publique générale Affero
     GNU v3.0 (AGPL-3.0) ; le dépôt contient LICENSE et LICENSE.zh.md.
   - L’AGPL-3.0 vous permet d’utiliser, de modifier et de redistribuer le logiciel, et
     ce même à des fins commerciales. Si vous offrez une version modifiée comme
     service en réseau, vous devez publier le code source de cette version modifiée.
   - Un usage commercial en code fermé, ou un usage commercial sans publier vos
     modifications, exige une licence commerciale distincte. Cette licence
     commerciale est un contrat parallèle à l’AGPL-3.0 ; elle ne change pas la
     licence d’origine.
   - Le nom « RemindSync », l’icône et la conception de l’interface appartiennent à
     l’auteur. En citant, en capturant ou en redistribuant, conservez la mention de
     l’auteur et l’avis de licence.

2. Le code de licence
   - La licence accorde le droit d’utiliser ce logiciel. Elle ne transfère pas la
     propriété du code et ne comporte aucun transfert de propriété.
   - Le code est vérifié hors ligne sur votre appareil : aucune requête réseau, aucun
     identifiant d’appareil, aucun comptage des activations, et rien qui cesserait de
     fonctionner si un serveur tombait.
   - Achat unique, pas d’abonnement. Le même code fonctionne sur vos propres
     appareils.
   - Les remboursements et le service après-vente suivent les règles de la plateforme
     d’achat (Afdian). Vérifiez l’appareil et les fonctions dont vous avez besoin
     avant d’acheter.
   - Une licence n’est pas un compte : elle n’offre aucun service cloud et ne garde
     rien pour vous.

3. Données, sauvegardes et force majeure
   - Vos données restent sur votre appareil ; lors d’une synchronisation, des fichiers
     chiffrés sont envoyés vers votre propre compte cloud. L’auteur n’a pas de
     serveur et ne peut donc ni voir, ni sauvegarder, ni restaurer, ni récupérer vos
     données.
   - Perdre la clé de synchronisation, c’est perdre les données déjà synchronisées.
     Notez la phrase de récupération de 12 mots et exportez de temps en autre une
     sauvegarde .ics.
   - L’auteur n’est pas responsable des pertes de données.

4. Enregistrement et limites de responsabilité
   - L’application n’exploite aucun serveur et ne propose pas de service
     d’information destiné au public sur internet ; le programme d’installation est
     distribué via des plateformes tierces déjà déclarées, donc l’auteur n’a aucune
     obligation d’enregistrement ICP ni d’enregistrement d’application.
   - L’adresse WebDAV que vous saisissez est votre propre service. Si vous utilisez un
     hébergeur et un domaine situés en Chine continentale, les obligations
     d’enregistrement et de conformité vous incombent en tant qu’exploitant, pas à
     l’auteur.
   - Les services tiers (votre cloud, les notifications système, la reconnaissance
     vocale) répondent de leur propre comportement et de leur disponibilité.

5. Avertissement
   - Le logiciel est fourni « tel quel ». Dans toute la mesure permise par la loi,
     l’auteur n’est responsable d’aucune perte directe, indirecte, fortuite ou
     consécutive résultant de l’utilisation ou de l’impossibilité d’utiliser le
     logiciel.
   - Aucune garantie n’est donnée que le logiciel est entièrement exempt d’erreurs,
     qu’il ne sera jamais interrompu ou qu’il convient à un usage particulier.
     Conservez vos propres sauvegardes de ce qui est important.
   - L’auteur est un développeur indépendant ; les fonctionnalités et les versions
     sont celles de la page officielle des versions.

6. Retours et mises à jour
   - Questions, idées et rapports de vulnérabilité vont sur la page des issues du
     dépôt. Le code source, la licence et le journal des modifications sont sur la page
     d’accueil du dépôt.
""";

const String termsDe = r"""
RemindSync Bedingungen und Lizenz
Gilt für: Handy 1.85.x / Desktop 1.3.x
Letzte Aktualisierung: 2026-11-09

In einem Satz: Das ist die Arbeit eines unabhängigen Entwicklers. Der Code ist Open Source, und die Lizenz liegt der App bei.

1. Urheberrecht und Lizenz
   - Der Quellcode dieses Projekts wird unter der GNU Affero General Public License
     v3.0 (AGPL-3.0) veröffentlicht; im Repository liegen LICENSE und
     LICENSE.zh.md.
   - AGPL-3.0 erlaubt dir, die Software zu nutzen, zu verändern und weiterzugeben,
     auch kommerziell. Wenn du eine veränderte Fassung als Netzwerkdienst anbietest,
     musst du deren Quellcode veröffentlichen.
   - Für geschlossene kommerzielle Nutzung – oder wenn du deine Änderungen nicht
     veröffentlichen willst – ist eine separate kommerzielle Lizenz nötig. Die
     kommerzielle Lizenz ist ein Vertrag parallel zu AGPL-3.0 und ändert die
     ursprüngliche Lizenz nicht.
   - Name „RemindSync“, Symbol und Oberflächengestaltung gehören dem Autor. Bei
     Zitaten, Screenshots und Weitergabe bitte Quellenangabe und Lizenzhinweis
     beibehalten.

2. Der Lizenzcode
   - Die Lizenz gewährt das Recht, diese Software zu nutzen. Sie überträgt weder das
     Urheberrecht am Quellcode noch irgendein Eigentum.
   - Der Code wird offline auf deinem Gerät geprüft: keine Netzwerkanfrage, keine
     Gerätekennung, keine Aktivierungszählung und nichts, das ausfallen würde, wenn
     ein Server offline ginge.
   - Einmalige Zahlung, kein Abonnement. Derselbe Code gilt auf deinen eigenen
     Geräten.
   - Erstattungen und After-Sales folgen den Regeln der Kaufplattform (Afdian).
     Prüfe vor dem Kauf Gerät und benötigte Funktionen.
   - Eine Lizenz ist kein Konto: Sie bietet keinen Cloud-Dienst und verwahrt für dich
     nichts.

3. Daten, Sicherung und höhere Gewalt
   - Deine Daten bleiben auf deinem Gerät; beim Synchronisieren werden verschlüsselte
     Dateien in dein eigenes Cloud-Konto hochgeladen. Der Autor betreibt keinen
     Server und kann deine Daten deshalb weder einsehen noch sichern noch
     wiederherstellen noch zurückholen.
   - Den Synchronisierungsschlüssel zu verlieren heißt, die synchronisierten Daten zu
     verlieren. Schreibe die 12-Wort-Wiederherstellungsphrase auf und exportiere
     regelmäßig eine .ics-Sicherung.
   - Der Autor haftet nicht für Datenverlust.

4. Registrierung und Verantwortungsgrenzen
   - Die App betreibt keinen Server und bietet keine öffentliche Internet-
     Informationsdienstleistung an; das Installationspaket wird über bereits
     registrierte Drittplattformen verteilt, daher hat der Autor keine Pflicht zur
     ICP- oder App-Registrierung.
   - Die von dir eingetragene WebDAV-Adresse ist dein eigener Dienst. Nutzt du einen
     Host und eine Domain innerhalb des chinesischen Festlands, liegen die
     Registrierungs- und Compliance-Pflichten bei dir als Betreiber, nicht beim
     Autor.
   - Das Verhalten und die Verfügbarkeit von Drittanbieterdiensten (deine Cloud,
     Systembenachrichtigungen, Spracherkennung) liegen in deren eigener Verantwortung.

5. Haftungsausschluss
   - Die Software wird „wie sie ist“ bereitgestellt. Im weitestmöglichen gesetzlich
     zulässigen Umfang haftet der Autor nicht für direkte, indirekte, zufällige oder
     Folgeschäden aus der Nutzung oder der Nichtnutzbarkeit der Software.
   - Es wird nicht garantiert, dass die Software fehlerfrei, jederzeit verfügbar oder
     für einen bestimmten Zweck geeignet ist. Sichere wichtige Daten selbst.
   - Der Autor ist ein unabhängiger Entwickler; Funktionen und Versionen richten
     sich nach der offiziellen Release-Seite.

6. Feedback und Updates
   - Fragen, Ideen und Sicherheitsmeldungen gehen an die Issues des Repositories.
     Quellcode, Lizenz und Änderungsprotokoll stehen auf der Startseite des
     Repositories.
""";
