/**
 * 节日识别（HarmonyOS 本地日期）。
 *
 * 所有判断都使用设备本地时间，不做时区转换；因此不同地区用户会看到
 * 自己日历上的节日。农历优先使用系统 ICU 的中国农历日历
 * (Intl.DateTimeFormat('zh-CN-u-ca-chinese'))；若设备不支持，则退回到
 * 2024-2032 年春节日期表 + 29/30 天交替的近似算法，并在页面注明
 * “农历为近似值”。这个回退只影响极端精简系统，不影响主流 HarmonyOS。
 */

export interface HolidayInfo {
  id: string;
  name: string;
  greeting: string;
  note: string;
  icon: string;
  dateLabel: string;
  memorial: boolean;
  /** rawfile 下的相对路径，空字符串表示使用主题色横幅 */
  image: string;
}

interface LunarDate {
  year: number;
  month: number;
  day: number;
  leap: boolean;
}

interface CnyDate {
  year: number;
  month: number;
  day: number;
}

interface DatePart {
  type: string;
  value: string;
}

const CNY_FALLBACK: CnyDate[] = [
  { year: 2024, month: 2, day: 10 },
  { year: 2025, month: 1, day: 29 },
  { year: 2026, month: 2, day: 17 },
  { year: 2027, month: 2, day: 6 },
  { year: 2028, month: 1, day: 26 },
  { year: 2029, month: 2, day: 13 },
  { year: 2030, month: 2, day: 3 },
  { year: 2031, month: 1, day: 23 },
  { year: 2032, month: 2, day: 11 }
];

const IMAGE_BY_ID: Map<string, string> = new Map<string, string>([
  ['newyear', 'holidays/newyear.jpg'],
  ['newyearseve', 'holidays/newyear.jpg'],
  ['spring', 'holidays/spring.jpg'],
  ['springeve', 'holidays/spring.jpg'],
  ['lantern', 'holidays/lantern.jpg'],
  ['xiaonian-n', 'holidays/spring.jpg'],
  ['xiaonian-s', 'holidays/spring.jpg'],
  ['midautumn', 'holidays/midautumn.jpg'],
  ['christmas', 'holidays/christmas.jpg'],
  ['national', 'holidays/national.jpg'],
  ['hkmo', 'holidays/national.jpg'],
  ['victory', 'holidays/national.jpg'],
  ['memorial', 'holidays/memorial.jpg']
]);

function lunarFromIntl(now: Date): LunarDate | undefined {
  try {
    const fmt: Intl.DateTimeFormat = new Intl.DateTimeFormat('zh-CN-u-ca-chinese', {
      month: 'numeric',
      day: 'numeric',
      year: 'numeric'
    });
    const parts: DatePart[] = fmt.formatToParts(now) as DatePart[];
    let month: number = 0;
    let day: number = 0;
    let year: number = 0;
    for (let i = 0; i < parts.length; i++) {
      if (parts[i].type === 'month') {
        month = Number(parts[i].value);
      } else if (parts[i].type === 'day') {
        day = Number(parts[i].value);
      } else if (parts[i].type === 'year' || parts[i].type === 'relatedYear') {
        year = Number(parts[i].value);
      }
    }
    if (month > 0 && day > 0) {
      return { year: year, month: month, day: day, leap: false };
    }
  } catch (e) {
    // 系统不带中国农历日历时走下面的回退。
  }
  return undefined;
}

function dayDiff(a: Date, b: Date): number {
  const ua: number = Date.UTC(a.getFullYear(), a.getMonth(), a.getDate());
  const ub: number = Date.UTC(b.getFullYear(), b.getMonth(), b.getDate());
  return Math.floor((ua - ub) / 86400000);
}

/**
 * 近似回退：以春节为锚点，把一年按 29/30 天交替切分。
 * 只用于系统 ICU 不支持中国农历的设备；注释明确说明这是近似值。
 */
function lunarFallback(now: Date): LunarDate | undefined {
  const y: number = now.getFullYear();
  let cny: CnyDate | undefined = undefined;
  for (let i = 0; i < CNY_FALLBACK.length; i++) {
    if (CNY_FALLBACK[i].year === y) {
      cny = CNY_FALLBACK[i];
      break;
    }
  }
  if (cny === undefined) {
    return undefined;
  }
  let diff: number = dayDiff(now, new Date(cny.year, cny.month - 1, cny.day));
  let lunarYear: number = y;
  if (diff < 0) {
    // 春节前仍属上一农历年，找上一年的春节。
    for (let i = 0; i < CNY_FALLBACK.length; i++) {
      if (CNY_FALLBACK[i].year === y - 1) {
        cny = CNY_FALLBACK[i];
        lunarYear = y - 1;
        diff = dayDiff(now, new Date(cny.year, cny.month - 1, cny.day));
        break;
      }
    }
  }
  if (cny === undefined || diff < 0) {
    return undefined;
  }
  const lengths: number[] = [30, 29, 30, 29, 30, 29, 30, 29, 30, 29, 30, 29];
  let month: number = 1;
  let day: number = diff + 1;
  while (month <= 12 && day > lengths[month - 1]) {
    day -= lengths[month - 1];
    month++;
  }
  if (month > 12) {
    return undefined;
  }
  return { year: lunarYear, month: month, day: day, leap: false };
}

function lunar(now: Date): LunarDate | undefined {
  const v: LunarDate | undefined = lunarFromIntl(now);
  return v !== undefined ? v : lunarFallback(now);
}

function pad(n: number): string {
  return n < 10 ? '0' + n : '' + n;
}

function make(id: string, name: string, greeting: string, note: string, icon: string,
  dateLabel: string, memorial: boolean): HolidayInfo {
  const image: string | undefined = IMAGE_BY_ID.get(id);
  return {
    id: id,
    name: name,
    greeting: greeting,
    note: note,
    icon: icon,
    dateLabel: dateLabel,
    memorial: memorial,
    image: image !== undefined ? image : ''
  };
}

function nthWeekday(now: Date, month: number, weekday: number, nth: number): boolean {
  if (now.getMonth() !== month) {
    return false;
  }
  const first: Date = new Date(now.getFullYear(), month, 1);
  const offset: number = (weekday - first.getDay() + 7) % 7;
  return now.getDate() === 1 + offset + (nth - 1) * 7;
}

function nextDay(now: Date): Date {
  return new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
}

/** 当前设备日期对应的节日；没有节日返回 undefined。 */
export function currentHoliday(now: Date): HolidayInfo | undefined {
  const m: number = now.getMonth() + 1;
  const d: number = now.getDate();
  const dateLabel: string = now.getFullYear() + '-' + pad(m) + '-' + pad(d);
  const l: LunarDate | undefined = lunar(now);

  if (m === 1 && d === 1) {
    return make('newyear', '元旦', '新年快乐', '新的一年，愿你继续向前。', '新', dateLabel, false);
  }
  if (m === 2 && d === 14) {
    return make('valentine', '情人节', '情人节快乐', '愿你被温柔以待。', '心', dateLabel, false);
  }
  if (m === 3 && d === 8) {
    return make('women', '妇女节', '节日快乐', '致敬每一位了不起的她。', '她', dateLabel, false);
  }
  if (l !== undefined && l.month === 1 && l.day === 1) {
    return make('spring', '春节', '春节快乐', '新春安康，万事顺意。', '春', dateLabel, false);
  }
  if (l !== undefined && l.month === 12 && l.day === 23) {
    return make('xiaonian-n', '小年（北方）', '小年快乐', '小年到，年味浓。', '年', dateLabel, false);
  }
  if (l !== undefined && l.month === 12 && l.day === 24) {
    return make('xiaonian-s', '小年（南方）', '小年快乐', '小年到，年味浓。', '年', dateLabel, false);
  }
  if (l !== undefined) {
    const nl: LunarDate | undefined = lunar(nextDay(now));
    if (nl !== undefined && nl.month === 1 && nl.day === 1) {
      return make('springeve', '除夕', '除夕快乐', '辞旧迎新，阖家团圆。', '夕', dateLabel, false);
    }
  }
  if (l !== undefined && l.month === 1 && l.day === 15) {
    return make('lantern', '元宵节', '元宵节快乐', '月圆人圆，灯火可亲。', '灯', dateLabel, false);
  }
  if (m === 4 && (d === 4 || d === 5)) {
    return make('qingming', '清明节', '清明安康', '慎终追远，珍惜当下。', '清', dateLabel, false);
  }
  if (m === 4 && d === 1) {
    return make('aprilfools', '愚人节', '愚人节快乐', '轻松一下，别当真。', '趣', dateLabel, false);
  }
  if (m === 5 && d === 1) {
    return make('labor', '劳动节', '劳动节快乐', '向每一位劳动者致敬。', '劳', dateLabel, false);
  }
  if (nthWeekday(now, 4, 0, 2)) {
    return make('mother', '母亲节', '母亲节快乐', '记得对妈妈说一声谢谢。', '爱', dateLabel, false);
  }
  if (m === 6 && d === 1) {
    return make('children', '儿童节', '儿童节快乐', '愿你永远保有好奇心。', '童', dateLabel, false);
  }
  if (nthWeekday(now, 5, 0, 3)) {
    return make('father', '父亲节', '父亲节快乐', '记得陪爸爸说说话。', '父', dateLabel, false);
  }
  if (m === 6 && d >= 15 && d <= 17) {
    return make('zhongkao', '中考', '中考加油', '沉着应考，落笔生花。', '中', dateLabel, false);
  }
  if (m === 6 && (d === 7 || d === 8)) {
    return make('gaokao', '高考', '高考加油', '愿你合上笔盖时，有战士收刀入鞘的骄傲。', '高', dateLabel, false);
  }
  if (l !== undefined && l.month === 5 && l.day === 5) {
    return make('dragonboat', '端午节', '端午安康', '粽叶飘香，平安顺遂。', '粽', dateLabel, false);
  }
  if (m === 7 && d === 1) {
    return make('hkmo', '港澳回归日', '庆祝回归', '1997 年 7 月 1 日香港回归祖国。', '归', dateLabel, false);
  }
  if (m === 9 && d === 3) {
    return make('victory', '中国人民抗日战争胜利纪念日', '铭记历史 · 珍爱和平',
      '1945 年 9 月 3 日，中国人民抗日战争胜利。', '和', dateLabel, false);
  }
  if (m === 9 && d === 10) {
    return make('teachers', '教师节', '教师节快乐', '感谢每一位引路人。', '师', dateLabel, false);
  }
  if (l !== undefined && l.month === 8 && l.day === 15) {
    return make('midautumn', '中秋节', '中秋快乐', '但愿人长久，千里共婵娟。', '月', dateLabel, false);
  }
  if (m === 10 && d === 1) {
    return make('national', '国庆节', '国庆节快乐', '愿山河锦绣，国泰民安。', '国', dateLabel, false);
  }
  if (l !== undefined && l.month === 9 && l.day === 9) {
    return make('double9', '重阳节', '重阳安康', '敬老爱老，岁岁安康。', '菊', dateLabel, false);
  }
  if (m === 10 && d === 31) {
    return make('halloween', '万圣节', '万圣节快乐', '今晚适合一点点冒险。', '南', dateLabel, false);
  }
  if (nthWeekday(now, 10, 4, 4)) {
    return make('thanksgiving', '感恩节', '感恩节快乐', '谢谢一路同行的你。', '恩', dateLabel, false);
  }
  if (m === 12 && d === 13) {
    return make('memorial', '南京大屠杀死难者国家公祭日', '铭记历史 · 珍爱和平',
      '缅怀遇难同胞，珍爱和平。', '念', dateLabel, true);
  }
  if (m === 12 && d === 20) {
    return make('hkmo', '港澳回归日', '庆祝回归', '1999 年 12 月 20 日澳门回归祖国。', '归', dateLabel, false);
  }
  if (m === 12 && d === 25) {
    return make('christmas', '圣诞节', '圣诞快乐', '愿平安与温暖常在。', '诞', dateLabel, false);
  }
  if (m === 12 && d === 31) {
    return make('newyearseve', '跨年夜', '新年快乐', '和这一年好好告别。', '跨', dateLabel, false);
  }
  return undefined;
}

/** 指定预设对应的图片；auto 使用当前节日图片。 */
export function presetImage(preset: string, holiday: HolidayInfo | undefined): string {
  if (preset === 'default') {
    return '';
  }
  if (preset === 'auto') {
    return holiday !== undefined ? holiday.image : '';
  }
  const image: string | undefined = IMAGE_BY_ID.get(preset);
  return image !== undefined ? image : '';
}

/** 供设置页展示的固定图片选项。 */
export interface HolidayPresetOption {
  id: string;
  name: string;
  image: string;
}

export function holidayPresets(): HolidayPresetOption[] {
  return [
    { id: 'auto', name: '自动跟随节日', image: '' },
    { id: 'default', name: '默认（无照片）', image: '' },
    { id: 'newyear', name: '新年 / 跨年', image: 'holidays/newyear.jpg' },
    { id: 'spring', name: '春节 / 除夕 / 小年', image: 'holidays/spring.jpg' },
    { id: 'lantern', name: '元宵 / 灯笼', image: 'holidays/lantern.jpg' },
    { id: 'midautumn', name: '中秋', image: 'holidays/midautumn.jpg' },
    { id: 'christmas', name: '圣诞', image: 'holidays/christmas.jpg' },
    { id: 'national', name: '国庆 / 回归 / 抗战', image: 'holidays/national.jpg' },
    { id: 'memorial', name: '国家公祭日', image: 'holidays/memorial.jpg' }
  ];
}
