import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/ai_client.dart';
import '../data/ai_config.dart';
import '../data/file_bridge.dart';
import '../data/platform_caps.dart';
import '../data/speech_bridge.dart';
import '../l10n/app_locale.dart';
import 'haptics.dart';
import 'spring_sheet.dart';
import 'theme.dart';

/// 「AI 智能录入」的那张纸：说一段、拍张照、丢个文件，AI 拆成清单。
///
/// 四路输入可以混着来：一边说一边补一张截图，最后一起交给 AI。
/// 识别结果**不会直接进清单**——上层会先弹一张验收页，用户逐条看过、
/// 改过、勾掉不要的，才真正落库。
class AiCaptureSheet extends StatefulWidget {
  const AiCaptureSheet({
    super.key,
    required this.onRecognize,
    this.onOpenSettings,
  });

  /// 去 AI 那边把内容拆成任务草稿。抛异常时界面显示一句人话。
  final Future<List<AiTaskDraft>> Function(
    String text,
    List<AiAttachment> attachments,
  ) onRecognize;

  /// 「还没配置 AI」时给一个跳设置的入口。
  final VoidCallback? onOpenSettings;

  @override
  State<AiCaptureSheet> createState() => _AiCaptureSheetState();
}

class _AiCaptureSheetState extends State<AiCaptureSheet> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();

  /// 正在听。
  bool _listening = false;

  /// 这次是不是本机（离线）识别。
  bool _onDevice = false;

  /// 已经选好的附件（只放图片；文本文件会拼进文字里）。
  final List<AiAttachment> _attachments = <AiAttachment>[];

  /// 附件的名字，界面上显示用。
  final List<String> _attachmentNames = <String>[];

  /// 语音识别里拼进来的文字（文件内容也拼在这里）。
  String _spoken = '';

  bool _busy = false;
  String? _error;

  Function()? _unsubscribe;

  @override
  void initState() {
    super.initState();
    // 没有语音识别的平台（比如现在的 iOS）压根不挂监听：原生那边没有这个
    // 实现，挂上去也只是等一个永远不会来的事件。
    if (PlatformCaps.supportsSpeechRecognition) {
      _unsubscribe = SpeechBridge.listen(_onSpeechEvent);
    }
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onSpeechEvent(SpeechEvent event) {
    if (!mounted) return;
    switch (event.type) {
      case 'ready':
        setState(() {
          _onDevice = event.text == 'onDevice';
          _error = null;
        });
      case 'partial':
        setState(() {
          _spoken = event.text;
          _syncText();
        });
      case 'final':
        setState(() {
          _spoken = event.text;
          _listening = false;
          _syncText();
        });
      case 'permissionDenied':
        setState(() {
          _listening = false;
          _error = tr('需要麦克风权限');
        });
      case 'error':
        setState(() {
          _listening = false;
          _error = tr('语音识别没有成功，请再试一次');
        });
    }
  }

  /// 把「语音/文件里的文字」和「用户自己敲的字」合成一段。
  ///
  /// 用户手动改过之后就不再覆盖他的编辑——说话写到一半把文字改了，
  /// 结果被识别结果冲掉，比没识别还让人火大。
  void _syncText() {
    final current = _text.text.trim();
    final spoken = _spoken.trim();
    if (current.isEmpty) {
      _text.text = spoken;
    } else if (spoken.isNotEmpty && !current.contains(spoken)) {
      _text.text = '$current\n$spoken';
    }
    _text.selection = TextSelection.collapsed(offset: _text.text.length);
  }

  Future<void> _toggleListening() async {
    Haptics.select();
    if (_listening) {
      await SpeechBridge.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    setState(() {
      _error = null;
      _spoken = '';
    });
    final ok = await SpeechBridge.start(languageTag: _languageTag());
    if (!mounted) return;
    if (!ok) {
      // 没权限：原生侧已经弹了授权框，等结果；如果原生不可用会推 error。
      final has = await SpeechBridge.hasPermission();
      if (!mounted) return;
      if (!has) {
        setState(() => _error = tr('需要麦克风权限'));
        return;
      }
      setState(() => _listening = true);
      return;
    }
    setState(() => _listening = true);
  }

  Future<void> _pickImage(ImageSource source) async {
    Haptics.select();
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        // 4K 以内足够 AI 看清，再大只是白占内存和流量。
        maxWidth: 2160,
        maxHeight: 2160,
        imageQuality: 88,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _attachments.add(
          AiAttachment(bytes: bytes, mime: picked.mimeType ?? 'image/jpeg'),
        );
        _attachmentNames.add(picked.name);
        _error = null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = tr('选图片失败：{msg}', args: {'msg': '$error'}));
    }
  }

  Future<void> _pickFile() async {
    Haptics.select();
    final file = await FileBridge.pick();
    if (!mounted) return;
    if (file == null) return;
    if (file.isImage) {
      setState(() {
        _attachments.add(AiAttachment(bytes: file.bytes, mime: file.mime));
        _attachmentNames.add(file.name);
        _error = null;
      });
      return;
    }
    if (file.isText) {
      final content = file.asText.trim();
      if (content.isEmpty) {
        setState(() => _error = tr('这个文件是空的'));
        return;
      }
      setState(() {
        _spoken = _spoken.isEmpty ? content : '$_spoken\n$content';
        _syncText();
        _error = null;
      });
      return;
    }
    setState(() => _error = tr('只支持图片和文本文件'));
  }

  Future<void> _submit() async {
    final text = _text.text.trim();
    if (text.isEmpty && _attachments.isEmpty) {
      setState(() => _error = tr('先说点什么，或者选一张图片'));
      return;
    }
    if (!AiConfig.current.isConfigured) {
      setState(() => _error = tr('AI 接口还没配置'));
      return;
    }
    Haptics.select();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final drafts = await widget.onRecognize(text, _attachments);
      if (!mounted) return;
      setState(() => _busy = false);
      if (drafts.isEmpty) {
        setState(() => _error = tr('没有识别出任务'));
        return;
      }
      Navigator.of(context).pop(drafts);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _messageFor(error);
      });
    }
  }

  /// 把异常翻译成一句人话：AI 那边抛的是词条 key。
  String _messageFor(Object error) {
    if (error is AiException) {
      switch (error.messageKey) {
        case 'ai.error.notConfigured':
          return tr('AI 接口还没配置');
        case 'ai.error.network':
          return tr('连不上接口，检查一下网络');
        case 'ai.error.http':
          return tr('接口返回错误，检查密钥和模型名');
        case 'ai.error.emptyResponse':
          return tr('模型没有返回内容');
        case 'ai.error.badFormat':
          return tr('返回格式看不懂，再试一次');
        case 'ai.error.emptyResult':
          return tr('没有识别出任务');
      }
    }
    return tr('识别失败：{msg}', args: {'msg': '$error'});
  }

  String _languageTag() {
    switch (resolveLocale(appLocale.value)) {
      case AppLocale.zhHans:
        return 'zh-CN';
      case AppLocale.zhHant:
        return 'zh-TW';
      case AppLocale.ja:
        return 'ja-JP';
      case AppLocale.es:
        return 'es-ES';
      case AppLocale.fr:
        return 'fr-FR';
      case AppLocale.de:
        return 'de-DE';
      case AppLocale.en:
        return 'en-US';
      case AppLocale.system:
        return 'zh-CN';
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Material(
      color: AppColors.page,
      borderRadius: AppRadius.sheet,
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                _grabber(),
                const SizedBox(height: AppGap.gapMd),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('智能录入'),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.close_rounded),
                      color: AppColors.inkSecondary,
                      tooltip: tr('关闭'),
                    ),
                  ],
                ),
                const SizedBox(height: AppGap.gapSm),
                Text(
                  tr('说一段话、拍张照或丢个文件，AI 拆成清单后由你确认。'),
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: AppColors.inkSecondary,
                  ),
                ),
                const SizedBox(height: AppGap.gapLg),
                // 录音按钮只在这台设备真的支持语音识别时才画：画了点了没反应
                // 比没有这个按钮更让人火大。
                if (PlatformCaps.supportsSpeechRecognition) ...[
                  _micButton(),
                  const SizedBox(height: AppGap.gapSm),
                  Center(
                    child: Text(
                      _listening
                          ? tr('正在听…（再点一下结束）')
                          : (_onDevice
                              ? tr('本机识别，不联网')
                              : tr('点一下开始说话')),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.inkMeta,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: AppGap.gapLg),
                TextField(
                  controller: _text,
                  focusNode: _focus,
                  maxLines: 5,
                  minLines: 3,
                  textInputAction: TextInputAction.newline,
                  style: const TextStyle(fontSize: 15, height: 1.4),
                  decoration: InputDecoration(
                    hintText: tr('说的话会出现在这里，可以直接改'),
                    hintStyle: TextStyle(color: AppColors.inkTertiary),
                    filled: true,
                    fillColor: AppColors.surface,
                    border: OutlineInputBorder(
                      borderRadius: AppRadius.control,
                      borderSide: BorderSide(color: AppColors.surfaceBorder),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: AppRadius.control,
                      borderSide: BorderSide(color: AppColors.surfaceBorder),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: AppRadius.control,
                      borderSide: BorderSide(color: AppColors.ink),
                    ),
                  ),
                ),
                const SizedBox(height: AppGap.gapMd),
                _attachmentRow(),
                if (_error != null) ...[
                  const SizedBox(height: AppGap.gapMd),
                  Text(
                    _error!,
                    style: const TextStyle(fontSize: 13, color: Color(0xFFE5484D)),
                  ),
                ],
                const SizedBox(height: AppGap.gapLg),
                _primaryButton(),
                const SizedBox(height: AppGap.gapSm),
                Text(
                  tr('内容会直接发给你填的接口，作者没有服务器。'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.4,
                    color: AppColors.inkMeta,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _grabber() {
    return Center(
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: AppColors.divider,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }

  Widget _micButton() {
    return Center(
      child: GestureDetector(
        onTap: _toggleListening,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 76,
          height: 76,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _listening ? const Color(0xFFE5484D) : AppColors.ink,
          ),
          child: Icon(
            _listening ? Icons.stop_rounded : Icons.mic_rounded,
            size: 32,
            color: AppColors.onInk,
          ),
        ),
      ),
    );
  }

  Widget _attachmentRow() {
    return Wrap(
      spacing: AppGap.gapSm,
      runSpacing: AppGap.gapSm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _chipButton(Icons.image_rounded, tr('选图片'), () => _pickImage(ImageSource.gallery)),
        _chipButton(Icons.photo_camera_rounded, tr('拍照'), () => _pickImage(ImageSource.camera)),
        _chipButton(Icons.attach_file_rounded, tr('选文件'), _pickFile),
        for (var i = 0; i < _attachmentNames.length; i++)
          InputChip(
            label: Text(
              _attachmentNames[i],
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
            onDeleted: () {
              setState(() {
                _attachments.removeAt(i);
                _attachmentNames.removeAt(i);
              });
            },
            deleteIcon: const Icon(Icons.close_rounded, size: 16),
            backgroundColor: AppColors.surface,
            side: BorderSide(color: AppColors.surfaceBorder),
          ),
      ],
    );
  }

  Widget _chipButton(IconData icon, String label, VoidCallback onTap) {
    return ActionChip(
      avatar: Icon(icon, size: 16, color: AppColors.inkSecondary),
      label: Text(label, style: const TextStyle(fontSize: 12.5)),
      onPressed: onTap,
      backgroundColor: AppColors.surface,
      side: BorderSide(color: AppColors.surfaceBorder),
    );
  }

  Widget _primaryButton() {
    final busy = _busy;
    return SizedBox(
      height: 48,
      child: FilledButton(
        onPressed: busy ? null : _submit,
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.ink,
          foregroundColor: AppColors.onInk,
          shape: RoundedRectangleBorder(borderRadius: AppRadius.control),
        ),
        child: busy
            ? Text(
                tr('AI 正在识别…'),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              )
            : Text(
                tr('识别成清单'),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
      ),
    );
  }
}

/// 打开「AI 智能录入」那张纸。
///
/// 平板上从右侧滑出，手机上从底部弹起——和「快捷新增」走同一套路由。
Future<List<AiTaskDraft>?> showAiCaptureSheet(
  BuildContext context, {
  required Future<List<AiTaskDraft>> Function(
    String text,
    List<AiAttachment> attachments,
  ) onRecognize,
  VoidCallback? onOpenSettings,
}) {
  Haptics.select();
  return showSpringSheet<List<AiTaskDraft>>(
    context,
    builder: (context) => AiCaptureSheet(
      onRecognize: onRecognize,
      onOpenSettings: onOpenSettings,
    ),
  );
}

/// 供测试用：把字节包成附件。
AiAttachment buildAttachment(Uint8List bytes, String mime) =>
    AiAttachment(bytes: bytes, mime: mime);
