/// 文件夹（原来的「清单」）：图标、按名称自动识别、按标题推荐。
///
/// 数据层不变：任务仍然用 `listName` 引用文件夹，`lists` 表只多了一列
/// `icon`（用户手动挑过的图标；为空 = 按名称自动识别）。这样同步格式
/// ——任务文档里的 `listName`、清单文档里的 `name`——一个字都不用改。
///
/// 这个文件里的中文字符串都是**数据**（默认文件夹名、识别关键词），
/// 不是界面文案，所以不进 `tr()`；显示时默认文件夹名会再走一次 `tr()`。
library;

import 'package:flutter/material.dart';
import 'package:flutter_mingcute/flutter_mingcute.dart';

/// 默认文件夹的名字。写进数据库，也是同步里任务 `listName` 的取值之一，
/// 所以必须保持中文原值，不能翻译。
const String kDefaultFolderName = '默认文件夹';

/// 一个文件夹图标的定义：id（存库用）、图标本身、识别关键词。
///
/// 图标全部是 MingCute 线性（line）矢量字形，随安装包离线可用，
/// 和设置页/工具栏里的那几颗是同一套，不依赖网络或额外资源。
class FolderIconSpec {
  const FolderIconSpec({
    required this.id,
    required this.icon,
    required this.keywords,
  });

  final String id;
  final IconData icon;

  /// 中文关键词按「包含」匹配；英文关键词按整词匹配（避免 read 命中 already）。
  final List<String> keywords;
}

/// 文件夹图标表（约 20 个生活常见类目）+ 名称识别。
class FolderIcons {
  FolderIcons._();

  /// 认不出时用的默认图标。
  static const String defaultId = 'folder';

  /// 全部可选的图标。第一个是默认（兜底）图标。
  ///
  /// 顺序有意义：识别不到具体类目时用第一个；同长度的关键词命中时，靠前的
  /// 类目优先。兜底图标放最前面，所以「默认/其它/未分类」这类词命中它。
  static const List<FolderIconSpec> all = <FolderIconSpec>[
    FolderIconSpec(
      id: defaultId,
      icon: MingCuteIcons.folderLine,
      keywords: <String>[
        '默认', '其它', '其他', '杂项', '未分类', '收件箱',
        'default', 'misc', 'other', 'others', 'inbox', 'general', 'unsorted',
      ],
    ),
    FolderIconSpec(
      id: 'work',
      icon: MingCuteIcons.briefcaseLine,
      keywords: <String>[
        '工作', '上班', '办公', '公司', '会议', '开会', '报告', '周报', '日报',
        '月报', '项目', '客户', '同事', '老板', '领导', '加班', '面试', '简历',
        '合同', '提案', '方案',
        'work', 'office', 'company', 'meeting', 'report', 'project', 'client',
        'business', 'job', 'boss', 'deadline', 'team',
      ],
    ),
    FolderIconSpec(
      id: 'study',
      icon: MingCuteIcons.schoolLine,
      keywords: <String>[
        '学习', '学校', '上课', '考试', '作业', '复习', '课程', '培训', '讲座',
        '论文', '英语', '单词', '刷题', '课',
        'study', 'school', 'class', 'course', 'exam', 'homework', 'learn',
        'learning', 'lecture', 'paper', 'training', 'lesson', 'test',
      ],
    ),
    FolderIconSpec(
      id: 'shopping',
      icon: MingCuteIcons.shoppingCart1Line,
      keywords: <String>[
        '购物', '超市', '买菜', '商场', '网购', '淘宝', '京东', '下单', '剁手',
        '采购', '买',
        'shop', 'shopping', 'market', 'supermarket', 'grocery', 'groceries',
        'buy', 'mall', 'purchase', 'order', 'costco', 'ikea',
      ],
    ),
    FolderIconSpec(
      id: 'sport',
      icon: MingCuteIcons.fitnessLine,
      keywords: <String>[
        '运动', '健身', '跑步', '锻炼', '游泳', '瑜伽', '骑行', '球', '马拉松',
        '拉伸', '散步',
        'sport', 'sports', 'gym', 'fitness', 'run', 'running', 'jog',
        'workout', 'swim', 'swimming', 'yoga', 'cycle', 'cycling', 'exercise',
        'marathon', 'walk',
      ],
    ),
    FolderIconSpec(
      id: 'travel',
      icon: MingCuteIcons.flightTakeoffLine,
      keywords: <String>[
        '旅行', '旅游', '出差', '机票', '酒店', '度假', '行程', '景点', '签证',
        '攻略',
        'travel', 'trip', 'flight', 'hotel', 'vacation', 'holiday', 'tour',
        'journey', 'itinerary', 'visa',
      ],
    ),
    FolderIconSpec(
      id: 'medical',
      icon: MingCuteIcons.hospitalLine,
      keywords: <String>[
        '医疗', '医院', '看病', '挂号', '复诊', '诊所', '牙医', '吃药', '买药',
        '药', '手术', '看医生',
        'medical', 'hospital', 'clinic', 'doctor', 'dentist', 'medicine',
        'meds', 'pill', 'pills', 'surgery', 'pharmacy',
      ],
    ),
    FolderIconSpec(
      id: 'health',
      icon: MingCuteIcons.heartLine,
      keywords: <String>[
        '健康', '体检', '养生', '复查', '疫苗', '营养', '体重', '血压',
        'health', 'wellness', 'checkup', 'check-up', 'nutrition', 'vaccine',
        'healthy',
      ],
    ),
    FolderIconSpec(
      id: 'finance',
      icon: MingCuteIcons.walletLine,
      keywords: <String>[
        '财务', '理财', '记账', '账单', '预算', '工资', '报销', '发票', '还款',
        '贷款', '投资', '股票', '基金', '保险', '税', '钱', '存款', '转账',
        'finance', 'financial', 'money', 'budget', 'bill', 'bills', 'invoice',
        'salary', 'loan', 'invest', 'investment', 'tax', 'payment', 'pay',
        'bank', 'expense', 'expenses', 'refund',
      ],
    ),
    FolderIconSpec(
      id: 'family',
      icon: MingCuteIcons.houseLine,
      keywords: <String>[
        '家庭', '家', '孩子', '宝宝', '爸妈', '父母', '老婆', '老公', '妻子',
        '丈夫', '家人', '亲戚', '儿子', '女儿', '爷爷', '奶奶',
        'family', 'home', 'kid', 'kids', 'baby', 'parent', 'parents', 'son',
        'daughter', 'wife', 'husband', 'mom', 'dad',
      ],
    ),
    FolderIconSpec(
      id: 'social',
      icon: MingCuteIcons.groupLine,
      keywords: <String>[
        '社交', '朋友', '聚会', '约会', '拜访', '聊天', '婚礼', '聚餐',
        'social', 'friend', 'friends', 'party', 'date', 'hangout', 'meetup',
        'chat', 'wedding', 'reunion',
      ],
    ),
    FolderIconSpec(
      id: 'fun',
      icon: MingCuteIcons.movieLine,
      keywords: <String>[
        '娱乐', '电影', '音乐', '游戏', '追剧', '演唱会', '展览', '看剧',
        '桌游',
        'fun', 'entertainment', 'movie', 'movies', 'music', 'game', 'games',
        'gaming', 'concert', 'theater', 'theatre', 'series', 'play',
      ],
    ),
    FolderIconSpec(
      id: 'food',
      icon: MingCuteIcons.forkKnifeLine,
      keywords: <String>[
        '饮食', '吃饭', '做饭', '餐厅', '外卖', '早餐', '午餐', '晚餐', '零食',
        '菜谱', '食材', '水果', '吃', '喝',
        'food', 'eat', 'eating', 'lunch', 'dinner', 'breakfast', 'meal',
        'restaurant', 'cook', 'cooking', 'snack', 'snacks', 'recipe', 'drink',
      ],
    ),
    FolderIconSpec(
      id: 'digital',
      icon: MingCuteIcons.deviceLine,
      keywords: <String>[
        '数码', '电脑', '手机', '平板', '耳机', '相机', '充电', '软件', '硬件',
        '设备', '路由器',
        'digital', 'computer', 'laptop', 'pc', 'phone', 'tablet', 'device',
        'devices', 'gadget', 'gadgets', 'tech', 'software', 'hardware',
        'camera', 'headphone', 'headphones', 'charger', 'router', 'iphone',
        'android',
      ],
    ),
    FolderIconSpec(
      id: 'chores',
      icon: MingCuteIcons.broomLine,
      keywords: <String>[
        '家务', '打扫', '清洁', '洗衣', '洗衣服', '收纳', '整理', '拖地', '洗碗',
        '倒垃圾',
        'chores', 'chore', 'clean', 'cleaning', 'laundry', 'tidy', 'sweep',
        'vacuum', 'dishes', 'mop',
      ],
    ),
    FolderIconSpec(
      id: 'reading',
      icon: MingCuteIcons.bookLine,
      keywords: <String>[
        '阅读', '读书', '看书', '书', '小说', '文章', '杂志', '笔记',
        'reading', 'read', 'book', 'books', 'novel', 'article', 'magazine',
      ],
    ),
    FolderIconSpec(
      id: 'sleep',
      icon: MingCuteIcons.moonLine,
      keywords: <String>[
        '睡眠', '睡觉', '早睡', '午睡', '休息', '打盹',
        'sleep', 'nap', 'rest', 'bedtime', 'bed', 'relax',
      ],
    ),
    FolderIconSpec(
      id: 'pet',
      icon: MingCuteIcons.pawLine,
      keywords: <String>[
        '宠物', '猫', '狗', '遛狗', '铲屎', '喂猫', '喂狗',
        'pet', 'pets', 'cat', 'cats', 'dog', 'dogs', 'puppy', 'kitten',
      ],
    ),
    FolderIconSpec(
      id: 'gift',
      icon: MingCuteIcons.giftLine,
      keywords: <String>[
        '礼物', '送礼', '生日', '纪念日', '节日', '红包', '惊喜',
        'gift', 'gifts', 'present', 'birthday', 'anniversary', 'surprise',
      ],
    ),
    FolderIconSpec(
      id: 'transport',
      icon: MingCuteIcons.carLine,
      keywords: <String>[
        '交通', '车', '开车', '地铁', '公交', '打车', '加油', '停车', '火车',
        '高铁', '机场', '快递', '取快递', '寄件', '包裹',
        'transport', 'transportation', 'car', 'drive', 'driving', 'bus',
        'train', 'subway', 'metro', 'taxi', 'parking', 'fuel', 'gas',
        'delivery', 'package', 'parcel', 'pickup', 'shipping', 'ship',
      ],
    ),
    FolderIconSpec(
      id: 'life',
      icon: MingCuteIcons.lotusLine,
      keywords: <String>[
        '生活', '日常', '琐事', '个人', '自己',
        'life', 'daily', 'routine', 'personal',
      ],
    ),
    FolderIconSpec(
      id: 'music',
      icon: MingCuteIcons.musicLine,
      keywords: <String>[
        '音乐', '歌', '歌曲', '演唱会', '乐器', '吉他', '钢琴', '耳机',
        'music', 'song', 'songs', 'concert', 'playlist', 'instrument', 'guitar', 'piano',
      ],
    ),
    FolderIconSpec(
      id: 'game',
      icon: MingCuteIcons.game2Line,
      keywords: <String>[
        '游戏', '开黑', '电竞', '手游', '主机', 'switch', 'steam', 'xbox', 'ps5',
        'game', 'games', 'gaming', 'playstation',
      ],
    ),
    FolderIconSpec(
      id: 'photo',
      icon: MingCuteIcons.cameraLine,
      keywords: <String>[
        '拍照', '摄影', '照片', '相机', '相册', '修图',
        'photo', 'photos', 'camera', 'photography', 'album',
      ],
    ),
    FolderIconSpec(
      id: 'coding',
      icon: MingCuteIcons.codeLine,
      keywords: <String>[
        '代码', '编程', '开发', '程序', '项目开发', '写代码',
        'code', 'coding', 'programming', 'development', 'dev', 'developer',
      ],
    ),
    FolderIconSpec(
      id: 'repair',
      icon: MingCuteIcons.hammerLine,
      keywords: <String>[
        '维修', '修理', '装修', '工具', '五金', '安装', '改造',
        'fix', 'repair', 'tool', 'tools', 'renovation', 'diy',
      ],
    ),
    FolderIconSpec(
      id: 'garden',
      icon: MingCuteIcons.flowerLine,
      keywords: <String>[
        '花园', '种花', '植物', '园艺', '多肉', '阳台', '种菜',
        'garden', 'gardening', 'plant', 'plants', 'flower', 'flowers', 'balcony',
      ],
    ),
    FolderIconSpec(
      id: 'bills',
      icon: MingCuteIcons.bankLine,
      keywords: <String>[
        '账单', '缴费', '水电', '燃气', '保险', '贷款', '房贷', '车贷', '理财',
        'bill', 'bills', 'payment', 'payments', 'loan', 'mortgage', 'insurance', 'bank',
      ],
    ),
    FolderIconSpec(
      id: 'baby',
      icon: MingCuteIcons.babyLine,
      keywords: <String>[
        '宝宝', '孩子', '育儿', '奶粉', '尿布', '儿童', '带娃',
        'baby', 'kid', 'kids', 'child', 'children', 'parenting',
      ],
    ),
    FolderIconSpec(
      id: 'coffee',
      icon: MingCuteIcons.drinkLine,
      keywords: <String>[
        '咖啡', '奶茶', '喝茶', '饮品', '下午茶', '咖啡厅',
        'coffee', 'tea', 'drink', 'drinks', 'cafe', 'café',
      ],
    ),
  ];

  /// id → 图标。未知 id（老数据/手改坏了）退回默认文件夹图标。
  static IconData iconFor(String? id) {
    for (final spec in all) {
      if (spec.id == id) return spec.icon;
    }
    return all.first.icon;
  }

  /// 名字里「能认出是什么类目」就返回那个类目 id，认不出返回 null。
  ///
  /// 规则：中文关键词按包含；英文按整词（前后不能紧挨着字母数字）。
  /// 多条命中时取最长的那条关键词（「买菜」优先于「买」），等长时取表里
  /// 靠前的类目。
  static String? categoryFor(String? text) {
    final source = (text ?? '').trim().toLowerCase();
    if (source.isEmpty) return null;
    String? bestId;
    var bestLength = 0;
    for (final spec in all) {
      for (final keyword in spec.keywords) {
        if (keyword.length <= bestLength) continue;
        if (!_hits(source, keyword)) continue;
        bestId = spec.id;
        bestLength = keyword.length;
      }
    }
    return bestId;
  }

  /// 按名字自动识别图标 id；认不出用默认文件夹图标。
  static String recognize(String? text) => categoryFor(text) ?? defaultId;

  /// 这个文件夹现在该用哪个图标：用户手动挑过的优先，否则按名字自动识别。
  ///
  /// 数据库 `lists.icon` 只在用户手动选过图标时才有值——所以重命名一个
  /// 没手选过图标的文件夹，图标会跟着新名字重新识别；手选过的保持原样。
  static String resolveIcon(String name, String? storedIcon) {
    final manual = (storedIcon ?? '').trim();
    if (manual.isNotEmpty) return manual;
    return recognize(name);
  }

  /// 这条任务该显示在哪个文件夹。
  ///
  /// `listName` 为空（老数据）、或指向一个已经不在文件夹表里的名字（比如
  /// 文件夹被删了但任务还保留着引用）时，归到默认文件夹——只做展示上的
  /// 归类，不改写库里的数据。
  static String folderForTask(String? listName, Iterable<String> folders) {
    final raw = (listName ?? '').trim();
    if (raw.isEmpty) return kDefaultFolderName;
    for (final name in folders) {
      if (name == raw) return raw;
    }
    return kDefaultFolderName;
  }

  /// 按标题推荐一个**已经存在**的文件夹；认不出、或没有同类文件夹时返回 null
  /// （这时不预选）。
  ///
  /// 例：标题「下午开会」→ 类目 work → 找到名字能识别成 work 的文件夹
  /// （比如「工作」）→ 推荐它。默认文件夹本身不参与推荐。
  static String? suggestFolder(String? title, Iterable<String> folders) {
    final category = categoryFor(title);
    if (category == null) return null;
    for (final name in folders) {
      final trimmed = name.trim();
      if (trimmed.isEmpty || trimmed == kDefaultFolderName) continue;
      if (categoryFor(trimmed) == category) return trimmed;
    }
    return null;
  }

  /// 一个文件夹名字里能认出类目时，返回类目 id（测试/调试用）。
  static String? categoryOfFolderName(String name) => categoryFor(name);

  static bool _hits(String source, String keyword) {
    if (keyword.isEmpty) return false;
    // 中文（或任何非 ASCII）关键词：直接找子串。
    if (!_isAscii(keyword)) return source.contains(keyword);
    final pattern = RegExp(
      '(?:^|[^a-z0-9])${RegExp.escape(keyword)}(?![a-z0-9])',
    );
    return pattern.hasMatch(source);
  }

  static bool _isAscii(String value) {
    for (final rune in value.runes) {
      if (rune > 0x7f) return false;
    }
    return true;
  }
}
