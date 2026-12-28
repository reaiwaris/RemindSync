import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'theme.dart';

/// The icon set from the design, as raw SVG source.
///
/// These come from the sheet the designer supplied rather than Material Icons,
/// because the shapes differ visibly at 24px: the checklist icon has two ticks and
/// a bullet, the calendar has a filled header, the hexagon is the settings
/// affordance. Material nearest equivalents read as a different app.
///
/// The artwork uses currentColor, which Flutter does not resolve, so [AppIcon]
/// paints it through a ColorFilter instead.
class AppIcons {
  AppIcons._();

  static const String listCheck = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 640 640"><!-- Icon from Font Awesome Solid by Dave Gandy - https://creativecommons.org/licenses/by/4.0/ --><path fill="currentColor" d="M197.8 100.3c10.9 7.6 13.5 22.6 5.9 33.4l-56 80c-4.1 5.8-10.5 9.5-17.6 10.1S116 222 111 217l-40-40c-9.3-9.4-9.3-24.6 0-34s24.6-9.3 34 0l19.8 19.8l39.6-56.6c7.6-10.9 22.6-13.5 33.4-5.9m0 160c10.9 7.6 13.5 22.6 5.9 33.4l-56 80c-4.1 5.8-10.5 9.5-17.6 10.1S116 382 111 377l-40-40c-9.4-9.4-9.4-24.6 0-33.9s24.6-9.4 33.9 0l19.8 19.8l39.6-56.6c7.6-10.9 22.6-13.5 33.4-5.9zM288 160c0-17.7 14.3-32 32-32h224c17.7 0 32 14.3 32 32s-14.3 32-32 32H320c-17.7 0-32-14.3-32-32m0 160c0-17.7 14.3-32 32-32h224c17.7 0 32 14.3 32 32s-14.3 32-32 32H320c-17.7 0-32-14.3-32-32m-64 160c0-17.7 14.3-32 32-32h288c17.7 0 32 14.3 32 32s-14.3 32-32 32H256c-17.7 0-32-14.3-32-32m-96-40c22.1 0 40 17.9 40 40s-17.9 40-40 40s-40-17.9-40-40s17.9-40 40-40"/></svg>
''';

  static const String cards = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 640 640"><!-- Icon from Font Awesome Solid by Dave Gandy - https://creativecommons.org/licenses/by/4.0/ --><path fill="currentColor" d="M384 224h96v-64h-96zm-288 0v-80c0-26.5 21.5-48 48-48h352c26.5 0 48 21.5 48 48v96c0 26.5-21.5 48-48 48H144c-26.5 0-48-21.5-48-48zm160 256h224v-64H256zm-160 0v-80c0-26.5 21.5-48 48-48h352c26.5 0 48 21.5 48 48v96c0 26.5-21.5 48-48 48H144c-26.5 0-48-21.5-48-48z"/></svg>
''';

  static const String wallet = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Google Material Icons by Material Design Authors - https://github.com/material-icons/material-icons/blob/master/LICENSE --><path fill="currentColor" d="M19 3H5c-1.1 0-2 .9-2 2v7c0 1.1.9 2 2 2h14c1.1 0 2-.9 2-2V5c0-1.1-.9-2-2-2m0 6h-3.14c-.47 0-.84.33-.97.78C14.53 11.04 13.35 12 12 12s-2.53-.96-2.89-2.22c-.13-.45-.5-.78-.97-.78H5V6c0-.55.45-1 1-1h12c.55 0 1 .45 1 1zm-3.13 7H20c.55 0 1 .45 1 1v2c0 1.1-.9 2-2 2H5c-1.1 0-2-.9-2-2v-2c0-.55.45-1 1-1h4.13c.47 0 .85.34.98.8a2.997 2.997 0 0 0 5.78 0c.13-.46.51-.8.98-.8"/></svg>
''';

  static const String bell = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><path fill="currentColor" d="M21.161 16.656a2.26 2.26 0 0 1-.41 1.088a2.27 2.27 0 0 1-1.89 1h-2.94a4.4 4.4 0 0 1-.23.788a4 4 0 0 1-2.18 2.178c-.495.2-1.026.298-1.56.29h-.08a3.9 3.9 0 0 1-1.44-.29a3.75 3.75 0 0 1-1.32-.87a3.85 3.85 0 0 1-.87-1.308a4.4 4.4 0 0 1-.23-.789h-2.82a2.24 2.24 0 0 1-1.94-.849a2.78 2.78 0 0 1-.26-2.367a6.7 6.7 0 0 1 .88-1.618a3.83 3.83 0 0 0 .82-1.768c0-2.886 0-3.865 1.58-5.743a5.7 5.7 0 0 1 1.9-1.478l.78-.38a.4.4 0 0 0 .1-.09a.3.3 0 0 0 .06-.13a3 3 0 0 1 1.905-2.142a3 3 0 0 1 2.835.434a2.72 2.72 0 0 1 1 1.758v.1a.35.35 0 0 0 .11.1l.72.35c.73.35 1.378.85 1.9 1.468c1.58 1.888 1.58 2.867 1.58 5.753c.134.69.44 1.336.89 1.878c.36.481.652 1.009.87 1.568c.164.332.247.698.24 1.069"/></svg>
''';

  static const String hexagon = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><path fill="currentColor" d="M20.662 6.998a4.9 4.9 0 0 0-1.791-1.801l-4.414-2.552a5 5 0 0 0-4.914 0L5.139 5.197A4.92 4.92 0 0 0 2.677 9.45v5.085a4.91 4.91 0 0 0 2.452 4.253l4.414 2.552a4.9 4.9 0 0 0 4.914 0l4.414-2.552a4.9 4.9 0 0 0 1.791-1.791c.432-.75.66-1.598.66-2.463V9.45c0-.86-.228-1.707-.66-2.452m-4.854 6.255l-.81 1.402a2.5 2.5 0 0 1-.921.93c-.384.22-.819.338-1.261.34h-1.632a2.56 2.56 0 0 1-1.26-.34a2.5 2.5 0 0 1-.922-.93l-.81-1.402a2.49 2.49 0 0 1 0-2.512l.81-1.4c.216-.39.535-.712.921-.932c.384-.22.819-.337 1.261-.34h1.632c.442.003.877.12 1.26.34c.385.223.703.544.921.931l.811 1.401a2.49 2.49 0 0 1 0 2.512"/></svg>
''';

  static const String calendar = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><path fill="currentColor" d="M17.75 3.935v-1.31a.75.75 0 1 0-1.5 0v1.25h-8.5v-1.25a.75.75 0 1 0-1.5 0v1.31a4.76 4.76 0 0 0-4 4.69v8.75A4.75 4.75 0 0 0 7 22.125h10a4.75 4.75 0 0 0 4.75-4.75v-8.75a4.76 4.76 0 0 0-4-4.69m-9.35 14h-1a.75.75 0 1 1 0-1.5h1a.75.75 0 1 1 0 1.5m0-3.08h-1a.75.75 0 1 1 0-1.5h1a.75.75 0 1 1 0 1.5m4.11 3.08h-1a.75.75 0 1 1 0-1.5h1a.75.75 0 1 1 0 1.5m0-3.08h-1a.75.75 0 1 1 0-1.5h1a.75.75 0 1 1 0 1.5m4.11 3.08h-1a.75.75 0 1 1 0-1.5h1a.75.75 0 1 1 0 1.5m0-3.08h-1a.75.75 0 1 1 0-1.5h1a.75.75 0 1 1 0 1.5m3.63-5H3.75v-1.25a3.24 3.24 0 0 1 2.5-3.15v1.15a.75.75 0 1 0 1.5 0v-1.25h8.5v1.25a.75.75 0 1 0 1.5 0v-1.15a3.24 3.24 0 0 1 2.5 3.15z"/></svg>
''';

  static const String chevronLeft = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><path fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5" d="m15.583 4l-6.587 6.587a2.013 2.013 0 0 0 0 2.826L15.583 20"/></svg>
''';

  static const String chevronRight = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><path fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5" d="m8.417 20l6.587-6.587a2.013 2.013 0 0 0 0-2.826L8.417 4"/></svg>
''';

  static const String edit = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><path fill="currentColor" d="M20.03 6.313a6.15 6.15 0 0 0-4.28-4.26a1.9 1.9 0 0 0-.91 0a1.9 1.9 0 0 0-.77.46l-1.82 1.83l-7.83 7.83a1.65 1.65 0 0 0-.52 1l-.49 3.42a1.74 1.74 0 0 0 .07.82c.09.262.237.502.43.7c.192.2.428.35.69.44q.283.09.58.09q.125.015.25 0l3.45-.49a2 2 0 0 0 1-.5l9.67-9.67a1.9 1.9 0 0 0 .45-.77a1.9 1.9 0 0 0 .03-.9m-1.47.5a.27.27 0 0 1-.07.13l-1.3 1.3l-3.35-3.31l1.29-1.3a.35.35 0 0 1 .13-.08a.24.24 0 0 1 .12 0a4.62 4.62 0 0 1 3.19 3.15a.3.3 0 0 1-.01.11m1.66 15.19H3.79a.75.75 0 1 1 0-1.5h16.42a.75.75 0 1 1 0 1.5z"/></svg>
''';

  /// 搜索/清单入口：三条粗细渐变的横杠（MingCute「list」，用户指定）。
  ///
  /// 以前这里是一枚自绘的加粗放大镜（正圆 + 45° 手柄，描边 2.6）。用户换成了
  /// 这个：三条杠本身自带「越来越细」的层次，填充式，和旁边那枚设置图标一个
  /// 分量，放在 28dp 上不会显得怯。
  static const String search = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from MingCute Icon by MingCute Design - https://github.com/Richard9394/MingCute/blob/main/LICENSE --><path fill="currentColor" d="M14.27 16.524c1.358.246 1.677 2.075.487 2.771A1.6 1.6 0 0 1 14 19.5h-4c-.624-.028-1.183-.376-1.406-.977c-.376-1.012.371-1.977 1.406-2.023h4Zm3-6c1.484.268 1.667 2.357.253 2.882A1.5 1.5 0 0 1 17 13.5H7c-.717-.032-1.344-.502-1.476-1.23c-.172-.953.543-1.728 1.476-1.77h10Zm3-6c1.727.312 1.616 2.892-.27 2.976H4c-.717-.032-1.344-.502-1.476-1.23C2.352 5.317 3.067 4.542 4 4.5h16Z"/></svg>
  ''';

  static const String delete = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><path fill="currentColor" d="M20.71 5.275h-4.69v-.89a2.37 2.37 0 0 0-.7-1.68a2.4 2.4 0 0 0-1.68-.7h-3.26a2.38 2.38 0 0 0-1.69.7a2.4 2.4 0 0 0-.7 1.68v.89H3.3a.75.75 0 1 0 0 1.5h1.43v11.76a3.48 3.48 0 0 0 1 2.46a3.54 3.54 0 0 0 2.46 1h7.62a3.47 3.47 0 0 0 3.47-3.47V6.775h1.42a.75.75 0 0 0 0-1.5zm-11.22-.89a.9.9 0 0 1 .549-.813a.9.9 0 0 1 .341-.067h3.26a.9.9 0 0 1 .812.544q.068.16.068.336v.89h-5zm5.24 13.07H9.29a1 1 0 0 1 0-2h5.44a1 1 0 0 1 0 2m0-4.35H9.29a1 1 0 0 1 0-2h5.44a1 1 0 0 1 0 2"/></svg>
''';

  /// 标签图标（Mage Icons 的 tag，用户提供）。
  static const String tag = '''
<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><path fill="currentColor" d="M21.52 11.615a3.3 3.3 0 0 0-.76-1l-7-7a4.56 4.56 0 0 0-3.25-1.35H5.59a3.31 3.31 0 0 0-3.32 3.31v4.92a4.58 4.58 0 0 0 1.35 3.26l7 7a3.3 3.3 0 0 0 1.08.72c.401.171.833.26 1.27.26a3.33 3.33 0 0 0 2.34-1l2.73-2.72l2.72-2.72a3.3 3.3 0 0 0 .72-1.08a3.35 3.35 0 0 0 0-2.54zm-12.37.28a2.87 2.87 0 1 1 2.87-2.87a2.88 2.88 0 0 1-2.87 2.9z"/></svg>''';

  /// 优先级图标：旗子（Mage Icons 的 flag）。
  ///
  /// 取自 icones.js.org（Iconify 图标浏览器）里的 Mage Icons 集合：和这一套
  /// 已有的 bell / calendar / globe 是同一个 24 网格、同样 1.5 的描边粗细，
  /// 混在一排图标按钮里不会显得是另外画的。
  static const String flag = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from MingCute Icon by MingCute Design - https://github.com/Richard9394/MingCute/blob/main/LICENSE --><path fill="currentColor" d="m19.064 8.969l1.864 4.66l.066.263c.053.483-.243.886-.678 1.057l-3.478 1.159c-1.466.449-3.002.469-4.453-.057c-.588-.214-1.093-.555-1.657-.813a4.8 4.8 0 0 0-3.622-.139c-.362.132-.768.35-1.106.519V21a1 1 0 0 1-.102.44c-.473.967-1.838.599-1.898-.44V5.236c.02-.563.149-1.094.448-1.577c.441-.714 1.135-1.122 1.9-1.412a6.8 6.8 0 0 1 4.645-.056c.629.221 1.164.59 1.769.857a4.8 4.8 0 0 0 1.702.402c.6.029 1.169-.068 1.742-.239l3.478-1.16c.817-.222 1.487.448 1.265 1.265Z"/></svg>
''';

  static const String folderCheck = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"><path d="m8.447 13.334l2 2a.757.757 0 0 0 1.076 0l4.03-4.03"/><path d="M21.25 9.883v7.698a3.083 3.083 0 0 1-3.083 3.083H5.833a3.083 3.083 0 0 1-3.083-3.083V6.419a3.083 3.083 0 0 1 3.083-3.083h3.084a3.08 3.08 0 0 1 2.57 1.377l.873 1.326a1.75 1.75 0 0 0 1.449.77h4.358a3.084 3.084 0 0 1 3.083 3.074"/></g></svg>
''';

  /// The add glyph: a thin plus, not Material's chunky `Icons.add`. Declared on a
  /// 32×32 grid so it renders at exactly the size of the three tab icons beside it
  /// — the bar uses 2.4px strokes, half the icon's weight at 32px.
  static const String plus = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32"><path fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" d="M16 5.6v20.8M5.6 16h20.8"/></svg>
''';

  /// The restore glyph: an arrow curling back to the left.
  ///
  /// Used by the recent list, where a left swipe puts a finished task back into
  /// the open list.
  static const String restore = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><path fill="currentColor" d="M13 3c-4.97 0-9 4.03-9 9H1l3.89 3.89.07.14L9 12H6c0-3.87 3.13-7 7-7s7 3.13 7 7-3.13 7-7 7c-1.93 0-3.68-.79-4.94-2.06l-1.42 1.42C8.27 19.99 10.51 21 13 21c4.97 0 9-4.03 9-9s-4.03-9-9-9m-1 5v5l4.28 2.54.72-1.21-3.5-2.08V8H12z"/></svg>
''';

  /// The undo glyph: an arrow turning back to the left.
  ///
  /// Used by the right swipe on a task that is already done: the gesture puts it
  /// back into the open list, so a tick would say the opposite.
  static const String undo = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"><path d="M9.32 3.5L4.11 8.71a1.214 1.214 0 0 0 0 1.724l5.21 5.209"/><path d="M20.249 20.5v-7.286a3.643 3.643 0 0 0-3.643-3.643H3.759"/></g></svg>
''';

  /// The eye glyph: "open this one and look at it".
  ///
  /// Used by the right swipe on the 近期完成 page, where the gesture opens the
  /// task instead of changing whether it is finished.
  static const String eye = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"><path d="M2.5 12S5.9 5.75 12 5.75 21.5 12 21.5 12 18.1 18.25 12 18.25 2.5 12 2.5 12z"/><circle cx="12" cy="12" r="2.75"/></g></svg>
''';

  /// The cloud glyphs: the sync badge in the header.
  ///
  /// Four states, one shape: a tick (everything is in sync), an arrow pointing
  /// into the cloud (this phone is pushing its changes up), an arrow pointing out
  /// of it (there is something to pull down) and a bar of alarm (the sync is not
  /// working, or nothing is set up yet).
  static const String cloudCheck = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Material Design Icons by Pictogrammers - https://github.com/Templarian/MaterialDesign/blob/master/LICENSE --><path fill="currentColor" d="M13 19c0 .34.04.67.09 1H6.5c-1.5 0-2.81-.5-3.89-1.57C1.54 17.38 1 16.09 1 14.58q0-1.95 1.17-3.48C3.34 9.57 4 9.43 5.25 9.15c.42-1.53 1.25-2.77 2.5-3.72S10.42 4 12 4c1.95 0 3.6.68 4.96 2.04S19 9.05 19 11c1.15.13 2.1.63 2.86 1.5c.51.57.84 1.21 1 1.92A5.9 5.9 0 0 0 19 13c-3.31 0-6 2.69-6 6m4.75.43l-1.59-1.59L15 19l2.75 3l4.75-4.75l-1.16-1.41z"/></svg>
''';

  /// The cloud with an arrow pointing into it: this device is pushing its changes.
  static const String cloudUpload = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Material Design Icons by Pictogrammers - https://github.com/Templarian/MaterialDesign/blob/master/LICENSE --><path fill="currentColor" d="M13 19c0 .34.04.67.09 1H6.5c-1.5 0-2.81-.5-3.89-1.57C1.54 17.38 1 16.09 1 14.58q0-1.95 1.17-3.48C3.34 9.57 4 9.43 5.25 9.15c.42-1.53 1.25-2.77 2.5-3.72S10.42 4 12 4c1.95 0 3.6.68 4.96 2.04S19 9.05 19 11c1.15.13 2.1.63 2.86 1.5c.51.57.84 1.21 1 1.92A5.9 5.9 0 0 0 19 13c-3.31 0-6 2.69-6 6m3-1h2v4h2v-4h2l-3-3z"/></svg>
''';

  /// The cloud with an arrow pointing out of it: there is something to pull down.
  static const String cloudSync = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Material Design Icons by Pictogrammers - https://github.com/Templarian/MaterialDesign/blob/master/LICENSE --><path fill="currentColor" d="M13 19c0 .34.04.67.09 1H6.5c-1.5 0-2.81-.5-3.89-1.57C1.54 17.38 1 16.09 1 14.58q0-1.95 1.17-3.48C3.34 9.57 4 9.43 5.25 9.15c.42-1.53 1.25-2.77 2.5-3.72S10.42 4 12 4c1.95 0 3.6.68 4.96 2.04S19 9.05 19 11c1.15.13 2.1.63 2.86 1.5c.51.57.84 1.21 1 1.92A5.9 5.9 0 0 0 19 13c-3.31 0-6 2.69-6 6m7-3h-2v4h-2l3 3l3-3h-2z"/></svg>
''';

  /// The cloud with a bar of alarm: the sync is broken, or not set up yet.
  static const String cloudAlert = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Material Design Icons by Pictogrammers - https://github.com/Templarian/MaterialDesign/blob/master/LICENSE --><path fill="currentColor" d="M21.86 12.5A4.3 4.3 0 0 0 19 11c0-1.95-.68-3.6-2.04-4.96S13.95 4 12 4c-1.58 0-3 .47-4.25 1.43s-2.08 2.19-2.5 3.72c-1.25.28-2.29.93-3.08 1.95S1 13.28 1 14.58c0 1.51.54 2.8 1.61 3.85C3.69 19.5 5 20 6.5 20h12c1.25 0 2.31-.44 3.19-1.31c.87-.88 1.31-1.94 1.31-3.19q0-1.725-1.14-3M13 17h-2v-2h2zm0-4h-2V7h2z"/></svg>
''';

  /// 「支持作者」：一杯热饮，用细线描出来，和设置页其它图标同一套笔触。
  static const String support = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><path fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5" d="M17 11h1c.932 0 1.398 0 1.765.152a2 2 0 0 1 1.083 1.083C21 12.602 21 13.068 21 14s0 1.398-.152 1.765a2 2 0 0 1-1.083 1.083C19.398 17 18.932 17 18 17h-1m-2-8H5c-.943 0-1.414 0-1.707.293S3 10.057 3 11v3c0 2.809 0 4.213.674 5.222a4 4 0 0 0 1.104 1.104C5.787 21 7.19 21 10 21s4.213 0 5.222-.674a4 4 0 0 0 1.104-1.104C17 18.213 17 16.81 17 14v-3c0-.943 0-1.414-.293-1.707S15.943 9 15 9m-5-6v2m4-2v2M6 3v2"/></svg>
''';

  /// The archive glyph: a box with a lid and a tick, used for "recently done".
  static const String archive = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><path fill="currentColor" d="M19.62 2.725H4.39A2.37 2.37 0 0 0 2 5.065v2.12a2.38 2.38 0 0 0 1.64 2.29v7.86a3.9 3.9 0 0 0 1.18 2.79a4 4 0 0 0 2.83 1.15h8.71a4 4 0 0 0 2.83-1.15a3.9 3.9 0 0 0 1.18-2.79v-7.86A2.38 2.38 0 0 0 22 7.235v-2.12a2.36 2.36 0 0 0-2.38-2.39m-4.08 10.64l-3.4 3.4a1.42 1.42 0 0 1-.985.41a1.4 1.4 0 0 1-.535-.11a1.25 1.25 0 0 1-.45-.31l-1.69-1.68a.75.75 0 1 1 1.06-1.06l1.62 1.62l3.32-3.33a.75.75 0 0 1 1.079-.019a.75.75 0 0 1-.019 1.079m5-6.18a.86.86 0 0 1-.88.85H4.39a.87.87 0 0 1-.89-.85v-2.12a.86.86 0 0 1 .89-.84h15.23a.85.85 0 0 1 .88.84z"/></svg>
''';

  /// The loop glyph: the small "repeats" control in the quick-add bar.
  ///
  /// Two arcs with a chevron on each end, drawn on the same 1.5px stroke as the
  /// rest of the line set so it sits next to the bell and the folder without
  /// shouting.
  static const String repeat = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from MingCute Icon by MingCute Design - https://github.com/Richard9394/MingCute/blob/main/LICENSE --><path fill="currentColor" d="M7.621 17.5H17c.359-.016.688-.118.966-.353c.348-.293.514-.701.534-1.147v-4c.009-.204.023-.331.094-.523c.479-1.291 2.333-1.291 2.812 0c.071.192.085.319.094.523v4c-.069 2.559-1.941 4.431-4.5 4.5H4a1.6 1.6 0 0 1-.727-.188c-.901-.499-.999-1.637-.334-2.373l3-3c.17-.153.283-.242.497-.329c1.218-.496 2.45.736 1.954 1.954c-.156.385-.484.651-.769.936m8.758-11H7c-.358.016-.688.118-.966.353c-.348.293-.514.701-.534 1.147v4a1.5 1.5 0 0 1-.094.523c-.479 1.291-2.333 1.291-2.812 0A1.5 1.5 0 0 1 2.5 12V8C2.569 5.441 4.441 3.569 7 3.5h13c.259.011.498.061.727.188c.901.499 1 1.637.334 2.373l-3 3c-.17.153-.283.242-.497.329c-1.218.496-2.45-.736-1.954-1.954c.156-.384.484-.651.769-.936"/></svg>
''';

  /// The expand glyph: four corner brackets pointing outwards.
  ///
  /// The quick-add bar's bottom-right button uses it to mean "open this into the
  /// full sheet" — corners out reads as growth, and it is the same metaphor the
  /// system uses for full screen.
  static const String expand = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"><path d="M9.5 4.5h-5v5"/><path d="M14.5 4.5h5v5"/><path d="M19.5 14.5v5h-5"/><path d="M4.5 14.5v5h5"/></g></svg>
''';
  static const String globe = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"><path d="M12 21.5a9.5 9.5 0 1 0 0-19a9.5 9.5 0 0 0 0 19"/><path d="M12 21.5c2.332 0 4.222-4.253 4.222-9.5S14.332 2.5 12 2.5S7.778 6.753 7.778 12s1.89 9.5 4.222 9.5M2.5 12h19"/></g></svg>
''';

  static const String moon = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><path fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5" d="M21.182 14.86A9.474 9.474 0 1 1 9.139 2.819a1.053 1.053 0 0 1 1.38 1.295a7.7 7.7 0 0 0-.085 4.642a7 7 0 0 0 4.81 4.811c1.52.45 3.14.42 4.643-.084a1.053 1.053 0 0 1 1.295 1.379"/></svg>
''';

  static const String palette = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"><path d="m16.527 11.46l-7.994 7.964a1.87 1.87 0 0 1-2.303.262l-1.235 1.229a1.114 1.114 0 0 1-1.591 0l-.319-.347a1.116 1.116 0 0 1 0-1.595l1.217-1.22a1.88 1.88 0 0 1 .262-2.316l7.947-7.964z"/><path d="M18.792 11.797a1.41 1.41 0 0 1-1.985 0l-4.68-4.643a1.418 1.418 0 0 1 .455-2.296a1.39 1.39 0 0 1 1.53.308l.57.562l1.845-2.223a2.805 2.805 0 0 1 3.9.07a2.82 2.82 0 0 1 .068 3.907L18.23 9.237l.562.572a1.397 1.397 0 0 1 0 1.988"/></g></svg>
''';

  static const String shieldCheck = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"><path d="m8.67 10.909l1.875 1.874a.71.71 0 0 0 1.008 0l3.777-3.777"/><path d="M20.672 11.89V6.61a1.93 1.93 0 0 0-1.32-1.831L14.438 3.14a7.8 7.8 0 0 0-4.876 0L4.648 4.778a1.93 1.93 0 0 0-1.32 1.83v5.28a7.71 7.71 0 0 0 3.603 6.524l4.048 2.544a1.93 1.93 0 0 0 2.042 0l4.047-2.544a7.71 7.71 0 0 0 3.604-6.523"/></g></svg>
''';

  static const String phone = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"><path d="M16.184 2.75H7.816c-.998 0-1.808.833-1.808 1.86v14.78c0 1.027.81 1.86 1.808 1.86h8.368c.998 0 1.808-.833 1.808-1.86V4.61c0-1.027-.81-1.86-1.808-1.86"/><path d="M12 18.773a.52.52 0 1 0 0-1.038a.52.52 0 0 0 0 1.038M10.003 5.272h3.994"/></g></svg>
''';

  static const String info = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path stroke-width="1.5" d="M12 21.5a9.5 9.5 0 1 0 0-19a9.5 9.5 0 0 0 0 19m.005-4.222v-6.333"/><path stroke-width="2" d="M11.956 7.443h.01"/></g></svg>
''';

  /// 逾期提醒：用户提供的 MingCute 警告三角。
  static const String warningOverdue = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from MingCute Icon by MingCute Design - https://github.com/Richard9394/MingCute/blob/main/LICENSE --><path fill="currentColor" d="M11.741 16.966a1 1 0 0 1-.607-.466c-.439-.759.29-1.69 1.127-1.465c.254.068.475.237.607.466c.439.759-.29 1.69-1.127 1.465m-.707-8.224c.226-.843 1.396-.997 1.832-.242c.101.175.121.302.134.5v4.001c-.03.45-.288.844-.741.965c-.656.176-1.217-.326-1.259-.965V9ZM3.213 20.341c-1.104-.129-1.653-1.272-1.146-2.238l8.634-14.955c.414-.648 1.24-.953 1.951-.596c.274.138.482.338.647.596l8.634 14.955c.263.501.265 1.076-.04 1.56c-.276.437-.751.67-1.259.69H3.366Zm1.019-1.988h15.536L12 4.898Z"/></svg>
''';

  static const String warning = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path stroke-width="1.5" d="M10.367 4.462L2.752 17.655a1.885 1.885 0 0 0 1.634 2.827h15.228a1.885 1.885 0 0 0 1.633-2.827L13.633 4.462a1.885 1.885 0 0 0-3.266 0m1.628 3.116v6.277"/><path stroke-width="2" d="M12.043 17.326h-.009"/></g></svg>
''';

  static const String checkCircle = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"><path d="m6.9 12.087l2.664 2.663a1.01 1.01 0 0 0 1.433 0l5.367-5.368"/><path d="M12 21.5a9.5 9.5 0 1 0 0-19a9.5 9.5 0 0 0 0 19"/></g></svg>
''';

  static const String archiveBox = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-width="1.5"><path stroke-linejoin="round" d="M4.382 8.813v8.5c0 .845.344 1.656.957 2.253a3.3 3.3 0 0 0 2.308.934h8.706c.866 0 1.696-.336 2.308-.934a3.15 3.15 0 0 0 .957-2.253v-8.5m0-5.313H4.382c-.901 0-1.632.714-1.632 1.594v2.125c0 .88.73 1.593 1.632 1.593h15.236c.901 0 1.632-.713 1.632-1.593V5.094c0-.88-.73-1.594-1.632-1.594"/><path stroke-miterlimit="10" d="M12 17v-5"/><path stroke-linejoin="round" d="m9.707 14.895l1.967 1.967a.46.46 0 0 0 .652 0l1.967-1.967"/></g></svg>
''';

  static const String chart = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><path fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.3" d="M6.209 12.324H4.401c-.579 0-1.048.47-1.048 1.048v6.83c0 .578.47 1.048 1.048 1.048H6.21c.58 0 1.049-.47 1.049-1.049v-6.829a1.05 1.05 0 0 0-1.049-1.049m6.694-9.573h-1.808c-.58 0-1.049.47-1.049 1.049V20.2c0 .58.47 1.049 1.05 1.049h1.807c.58 0 1.049-.47 1.049-1.049V3.8c0-.58-.47-1.049-1.05-1.049m6.696 5.176H17.79c-.58 0-1.049.47-1.049 1.05V20.2c0 .58.47 1.049 1.049 1.049h1.808a1.05 1.05 0 0 0 1.049-1.049V8.976c0-.58-.47-1.049-1.05-1.049"/></svg>
  ''';

  /// 许可证（一张带勾的证书）：首页那颗悬浮按钮的图标。
  ///
  /// 和 `bell` / `hexagon` / `calendar` 同属 Mage Icons 那一套，线条和体量
  /// 一致，几颗并排时不会显得是两套图标。
  static const String license = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><path fill="currentColor" d="M20.92 5.037a2.63 2.63 0 0 0-1.314-.966l-4.939-1.643a8.56 8.56 0 0 0-5.344 0L4.393 4.07a2.66 2.66 0 0 0-1.816 2.522v5.297a8.5 8.5 0 0 0 1.053 4.088a8.4 8.4 0 0 0 2.9 3.064l4.059 2.561a2.71 2.71 0 0 0 2.822 0l4.06-2.561a8.44 8.44 0 0 0 3.952-7.152V6.593a2.65 2.65 0 0 0-.502-1.556m-5.025 4.755l-3.673 3.644a1.8 1.8 0 0 1-.531.367c-.204.08-.42.123-.638.126a1.8 1.8 0 0 1-.638-.126a1.7 1.7 0 0 1-.541-.367L8.066 11.63a.966.966 0 1 1 1.373-1.363l1.614 1.614l3.45-3.46a.967.967 0 0 1 1.363 1.372z"/></svg>
  ''';

  /// 对勾（描边）：功能对比表里「这一项有 / 没有」的那一列。
  ///
  /// 和 `license` 同属 Mage Icons 那一套：同样 24 网格、1.5 的描边粗细。
  /// 描边版（不是实心版）放在表格里更轻，一列五个勾也不会吵。
  static const String check = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><!-- Icon from Mage Icons by MageIcons - https://github.com/Mage-Icons/mage-icons/blob/main/License.txt --><path fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5" d="m4.5 11.795l4.221 4.221a1.596 1.596 0 0 0 2.272 0L19.5 7.51"/></svg>
  ''';

  /// 文件夹页签 / 文件夹入口：用户提供的那枚双层文件夹（描边 2，24 网格）。
  ///
  /// 底部栏和工具栏都用它——和 `listCheck` / `calendar` 摆在一起时是一套
  /// 线稿，不引入另一套视觉。
  static const String folder = '''
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 24 24"><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="2"><path d="M21.5 16.164c.313-.386.5-.878.5-1.414V9.6c0-1.26 0-1.89-.245-2.371a2.25 2.25 0 0 0-.983-.984C20.29 6 19.66 6 18.4 6h-3.612c-2.402 0-3.15-3-5.46-3H8.25c-.617 0-1.176.248-1.582.65"/><path d="M2 10.328V17.4c0 1.26 0 1.89.245 2.372a2.25 2.25 0 0 0 .983.983C3.71 21 4.34 21 5.6 21h8.8c1.26 0 1.89 0 2.371-.245a2.25 2.25 0 0 0 .984-.983C18 19.29 18 18.66 18 17.4v-3.8c0-1.26 0-1.89-.245-2.371a2.25 2.25 0 0 0-.983-.984C16.29 10 15.66 10 14.4 10h-3.612c-2.402 0-3.15-3-5.46-3c-1.004 0-1.506 0-1.905.157a2.25 2.25 0 0 0-1.266 1.266C2 8.822 2 9.323 2 10.328"/></g></svg>
  ''';
}

/// Renders one of the design icons at a given size and colour.

class AppIcon extends StatelessWidget {
  const AppIcon(this.svg, {super.key, this.size = 24, this.color});

  final String svg;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      svg,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color ?? AppColors.ink, BlendMode.srcIn),
    );
  }
}

/// An icon that breathes while something is happening.
///
/// The cloud in the header uses this while a sync is running: the shape says
/// "sync", the motion says "right now, not later". Rotation would be wrong —
/// a cloud is not a wheel — so the glyph swells and fades instead, slowly
/// enough to read as "working" rather than "something went wrong".
class BusyAppIcon extends StatefulWidget {
  const BusyAppIcon(this.svg, {super.key, this.size = 24, this.color});

  final String svg;
  final double size;
  final Color? color;

  @override
  State<BusyAppIcon> createState() => _BusyAppIconState();
}

class _BusyAppIconState extends State<BusyAppIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = CurvedAnimation(parent: _controller, curve: Curves.easeInOut);
    return AnimatedBuilder(
      animation: curve,
      builder: (context, child) {
        final t = curve.value;
        return Opacity(
          opacity: 0.55 + 0.45 * t,
          child: Transform.scale(scale: 0.93 + 0.07 * t, child: child),
        );
      },
      child: AppIcon(widget.svg, size: widget.size, color: widget.color),
    );
  }
}
