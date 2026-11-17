import 'preferences.dart';

/// 「AI 智能录入」的配置。
///
/// ## 为什么不配在服务端
///
/// 用户自己填接口地址和密钥：识别内容从设备**直接**发到那个接口，作者这边
/// 没有服务器、看不到任何内容。密钥与接口地址只存在本机，**不进网盘同步**
/// （同步只搬外观那几个数字，见 `appearance_sync.dart`）——换设备要自己再填一次，
/// 这是故意的：密钥不该躺在网盘里。
class AiConfig {
  const AiConfig({
    this.enabled = false,
    this.baseUrl = defaultBaseUrl,
    this.apiKey = '',
    this.model = defaultModel,
    this.visionModel = '',
    this.transcribeModel = defaultTranscribeModel,
    this.timeoutSeconds = 60,
  });

  /// OpenAI 兼容接口的默认地址。其它兼容服务（DeepSeek、Moonshot、通义……）
  /// 填各自的地址即可，协议是一样的。
  static const String defaultBaseUrl = 'https://api.openai.com/v1';

  static const String defaultModel = 'gpt-4o-mini';

  /// 默认转写模型。
  static const String defaultTranscribeModel = 'whisper-1';

  /// 总开关。关掉时「加号」走原来的手动输入，跟以前一模一样。
  final bool enabled;

  /// 接口根地址，不带结尾斜杠。例如 `https://api.openai.com/v1`。
  final String baseUrl;

  /// API 密钥。
  final String apiKey;

  /// 文字识别的模型名。
  final String model;

  /// 看图用的模型名。留空表示和 [model] 同一个——但不是所有模型都支持图片，
  /// 支持图的多半另有一个更贵的型号，分开填更省。
  final String visionModel;

  /// 单次请求的超时秒数。
  final int timeoutSeconds;

  /// 语音转写用的模型名。
  ///
  /// 只在「系统语音识别不可用」时才会用到：录一段音频发到
  /// `/audio/transcriptions`，让这个模型把话转成文字。任何 OpenAI 兼容的
  /// 转写模型都行（`whisper-1`、`gpt-4o-transcribe`、`sensevoice` 之类）。
  final String transcribeModel;

  /// 能不能发请求：开关打开、地址、密钥、模型都齐了。
  bool get isConfigured =>
      enabled &&
      baseUrl.trim().isNotEmpty &&
      apiKey.trim().isNotEmpty &&
      model.trim().isNotEmpty;

  /// 能不能做语音转写：接口配好了，而且填了转写模型。
  bool get canTranscribe => isConfigured && transcribeModel.trim().isNotEmpty;

  /// 有没有单独配看图模型。
  bool get hasVisionModel => visionModel.trim().isNotEmpty;

  /// 界面上显示的密钥：只露出头尾，中间用点盖住。
  ///
  /// 截图、录屏、借用别人手机时不该一眼看到整把钥匙。
  String get maskedApiKey {
    final key = apiKey.trim();
    if (key.isEmpty) return '';
    if (key.length <= 8) return '••••';
    return '${key.substring(0, 4)}${'•' * 6}${key.substring(key.length - 4)}';
  }

  /// 拼出完整地址。末尾多余的斜杠去掉，免得拼出 `//chat/completions`。
  String get endpoint {
    final base = baseUrl.trim();
    if (base.isEmpty) return '';
    final trimmed = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return '$trimmed/chat/completions';
  }

  /// 语音转写的地址：同一个根地址下的 `/audio/transcriptions`。
  String get audioEndpoint {
    final base = baseUrl.trim();
    if (base.isEmpty) return '';
    final trimmed = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return '$trimmed/audio/transcriptions';
  }

  AiConfig copyWith({
    bool? enabled,
    String? baseUrl,
    String? apiKey,
    String? model,
    String? visionModel,
    String? transcribeModel,
    int? timeoutSeconds,
  }) {
    return AiConfig(
      enabled: enabled ?? this.enabled,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      model: model ?? this.model,
      visionModel: visionModel ?? this.visionModel,
      transcribeModel: transcribeModel ?? this.transcribeModel,
      timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
    );
  }

  // —— 存储 ——

  static const String _kEnabled = 'ai_enabled';
  static const String _kBaseUrl = 'ai_base_url';
  static const String _kApiKey = 'ai_api_key';
  static const String _kModel = 'ai_model';
  static const String _kVisionModel = 'ai_vision_model';
  static const String _kTranscribeModel = 'ai_transcribe_model';
  static const String _kTimeout = 'ai_timeout';

  /// 当前配置。启动时读一次，之后由设置页改写。
  static AiConfig current = const AiConfig();

  /// 从本地读一遍。读不到就用默认值。
  static Future<AiConfig> load() async {
    final enabled = (await PrefsBackend.read(_kEnabled)) == '1';
    final baseUrl = await PrefsBackend.read(_kBaseUrl);
    final apiKey = await PrefsBackend.read(_kApiKey);
    final model = await PrefsBackend.read(_kModel);
    final visionModel = await PrefsBackend.read(_kVisionModel);
    final transcribeModel = await PrefsBackend.read(_kTranscribeModel);
    final timeout = int.tryParse((await PrefsBackend.read(_kTimeout)) ?? '');
    current = AiConfig(
      enabled: enabled,
      baseUrl: (baseUrl == null || baseUrl.isEmpty) ? defaultBaseUrl : baseUrl,
      apiKey: apiKey ?? '',
      model: (model == null || model.isEmpty) ? defaultModel : model,
      visionModel: visionModel ?? '',
      transcribeModel: (transcribeModel == null || transcribeModel.isEmpty)
          ? defaultTranscribeModel
          : transcribeModel,
      timeoutSeconds: (timeout == null || timeout <= 0) ? 60 : timeout,
    );
    return current;
  }

  /// 写回本地。
  static Future<void> save(AiConfig config) async {
    current = config;
    await PrefsBackend.write(_kEnabled, config.enabled ? '1' : '0');
    await PrefsBackend.write(_kBaseUrl, config.baseUrl);
    await PrefsBackend.write(_kApiKey, config.apiKey);
    await PrefsBackend.write(_kModel, config.model);
    await PrefsBackend.write(_kVisionModel, config.visionModel);
    await PrefsBackend.write(_kTranscribeModel, config.transcribeModel);
    await PrefsBackend.write(_kTimeout, config.timeoutSeconds.toString());
  }
}
