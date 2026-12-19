/**
 * Folder glyphs for the desktop/web folder system.
 *
 * Uses Lucide's line icons (never filled) and the same category ids the phone
 * writes for a user-picked folder icon. A folder whose stored icon is still the
 * auto placeholder ("list") is recognised from its name; unknown ids fall back
 * to the plain folder.
 */
import {
  Baby,
  BookOpen,
  Briefcase,
  Brush,
  Camera,
  Car,
  Coffee,
  Code,
  Dumbbell,
  Film,
  Flower2,
  Folder,
  Gamepad2,
  Gift,
  GraduationCap,
  Hammer,
  HeartPulse,
  House,
  Moon,
  Music,
  PawPrint,
  Plane,
  Receipt,
  ShoppingCart,
  Smartphone,
  Sparkles,
  Stethoscope,
  Users,
  Utensils,
  Wallet,
  type LucideIcon,
} from 'lucide-react';

export interface FolderIconCategory {
  id: string;
  Icon: LucideIcon;
  keywords: string[];
}

export const FOLDER_ICON_CATEGORIES: FolderIconCategory[] = [
  { id: 'folder', Icon: Folder, keywords: ['默认', '其它', '其他', '未分类', '收件箱', 'default', 'misc', 'other', 'inbox'] },
  { id: 'work', Icon: Briefcase, keywords: ['工作', '上班', '办公', '公司', '会议', '开会', '报告', '周报', '项目', '客户', '同事', '老板', '合同', '方案', 'work', 'office', 'company', 'meeting', 'report', 'project', 'client', 'business', 'job'] },
  { id: 'study', Icon: GraduationCap, keywords: ['学习', '学校', '上课', '考试', '作业', '复习', '课程', '培训', '讲座', '论文', '英语', '单词', '刷题', 'study', 'school', 'class', 'course', 'exam', 'homework', 'learn', 'lecture', 'training', 'lesson'] },
  { id: 'shopping', Icon: ShoppingCart, keywords: ['购物', '超市', '买菜', '商场', '网购', '淘宝', '京东', '下单', '采购', '买', 'shop', 'shopping', 'market', 'supermarket', 'grocery', 'buy', 'mall', 'order'] },
  { id: 'sport', Icon: Dumbbell, keywords: ['健身', '运动', '跑步', '锻炼', '瑜伽', '游泳', '球馆', 'gym', 'sport', 'sports', 'fitness', 'workout', 'run', 'running', 'yoga', 'swim'] },
  { id: 'travel', Icon: Plane, keywords: ['旅行', '旅游', '出差', '机票', '酒店', '行程', '度假', 'travel', 'trip', 'flight', 'hotel', 'vacation', 'tour'] },
  { id: 'medical', Icon: Stethoscope, keywords: ['看病', '医院', '医生', '体检', '药', '复查', '挂号', 'medical', 'hospital', 'doctor', 'clinic', 'medicine', 'checkup'] },
  { id: 'health', Icon: HeartPulse, keywords: ['健康', '身体', '血压', '睡眠', '用药', 'health', 'healthy', 'wellness'] },
  { id: 'finance', Icon: Wallet, keywords: ['钱', '理财', '记账', '工资', '报销', '预算', '投资', 'finance', 'money', 'budget', 'expense', 'salary', 'invest'] },
  { id: 'family', Icon: House, keywords: ['家庭', '家', '家务', '亲人', '爸妈', '家里', 'family', 'home', 'house', 'parents'] },
  { id: 'social', Icon: Users, keywords: ['社交', '朋友', '聚会', '约会', '群', '人脉', 'social', 'friends', 'party', 'meetup', 'network'] },
  { id: 'fun', Icon: Film, keywords: ['娱乐', '电影', '追剧', '综艺', '演出', 'fun', 'movie', 'movies', 'show', 'entertainment'] },
  { id: 'food', Icon: Utensils, keywords: ['吃饭', '美食', '餐厅', '做饭', '外卖', '饮食', 'food', 'meal', 'restaurant', 'cook', 'cooking', 'eat'] },
  { id: 'digital', Icon: Smartphone, keywords: ['数码', '手机', '电脑', '电子', '设备', '数码产品', 'digital', 'device', 'devices', 'phone', 'computer', 'electronics'] },
  { id: 'chores', Icon: Brush, keywords: ['家务', '打扫', '清洁', '整理', '收纳', '洗', 'chores', 'clean', 'cleaning', 'tidy', 'chore'] },
  { id: 'reading', Icon: BookOpen, keywords: ['阅读', '看书', '读书', '书单', 'read', 'reading', 'book', 'books'] },
  { id: 'sleep', Icon: Moon, keywords: ['睡觉', '作息', '晚安', '休息', 'sleep', 'bedtime', 'rest'] },
  { id: 'pet', Icon: PawPrint, keywords: ['宠物', '猫', '狗', '遛狗', '铲屎', 'pet', 'pets', 'cat', 'dog'] },
  { id: 'gift', Icon: Gift, keywords: ['礼物', '送礼', '生日', '纪念日', '节日', 'gift', 'gifts', 'birthday', 'present'] },
  { id: 'transport', Icon: Car, keywords: ['交通', '车', '开车', '地铁', '公交', '打车', '加油', '停车', '火车', '高铁', '机场', '快递', '取快递', '寄件', 'transport', 'car', 'drive', 'bus', 'train', 'subway', 'taxi', 'parking', 'delivery', 'package'] },
  { id: 'life', Icon: Sparkles, keywords: ['生活', '日常', '琐事', '个人', '自己', 'life', 'daily', 'routine', 'personal'] },
  { id: 'music', Icon: Music, keywords: ['音乐', '歌', '歌曲', '演唱会', '乐器', '吉他', '钢琴', 'music', 'song', 'concert', 'playlist'] },
  { id: 'game', Icon: Gamepad2, keywords: ['游戏', '开黑', '电竞', '手游', 'switch', 'steam', 'xbox', 'game', 'games', 'gaming'] },
  { id: 'photo', Icon: Camera, keywords: ['拍照', '摄影', '照片', '相机', '相册', 'photo', 'camera', 'photography'] },
  { id: 'coding', Icon: Code, keywords: ['代码', '编程', '开发', '程序', 'code', 'coding', 'programming', 'development'] },
  { id: 'repair', Icon: Hammer, keywords: ['维修', '修理', '装修', '工具', '五金', '安装', 'fix', 'repair', 'tool', 'renovation'] },
  { id: 'garden', Icon: Flower2, keywords: ['花园', '种花', '植物', '园艺', '多肉', '阳台', '种菜', 'garden', 'plant', 'flower', 'balcony'] },
  { id: 'bills', Icon: Receipt, keywords: ['账单', '缴费', '水电', '燃气', '保险', '贷款', '房贷', '车贷', 'bill', 'bills', 'payment', 'loan', 'mortgage', 'insurance', 'bank'] },
  { id: 'baby', Icon: Baby, keywords: ['宝宝', '孩子', '育儿', '奶粉', '尿布', '儿童', '带娃', 'baby', 'kid', 'kids', 'child', 'children'] },
  { id: 'coffee', Icon: Coffee, keywords: ['咖啡', '奶茶', '喝茶', '饮品', '下午茶', 'coffee', 'tea', 'drink', 'cafe'] },
];

const BY_ID = new Map(FOLDER_ICON_CATEGORIES.map((category) => [category.id, category]));

function hits(source: string, keyword: string): boolean {
  if (/^[a-z0-9 ]+$/.test(keyword)) {
    return new RegExp(`(^|[^a-z0-9])${keyword.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}([^a-z0-9]|$)`, 'i').test(source);
  }
  return source.includes(keyword);
}

/** Recognise a life category from a folder name. */
export function recogniseFolder(name: string): string | null {
  const source = name.trim().toLowerCase();
  if (!source) return null;
  let best: string | null = null;
  let bestLength = 0;
  for (const category of FOLDER_ICON_CATEGORIES) {
    for (const keyword of category.keywords) {
      if (keyword.length <= bestLength) continue;
      if (!hits(source, keyword)) continue;
      best = category.id;
      bestLength = keyword.length;
    }
  }
  return best;
}

export function folderCategory(icon: string | undefined | null, name: string): FolderIconCategory {
  if (icon && icon !== 'list' && BY_ID.has(icon)) return BY_ID.get(icon)!;
  const byName = recogniseFolder(name);
  return (byName && BY_ID.get(byName)) || BY_ID.get('folder')!;
}
