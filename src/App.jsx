import { lazy, Suspense, useEffect, useLayoutEffect, useMemo, useRef, useState, useId, useSyncExternalStore } from 'react'
import { invoke } from '@tauri-apps/api/core'
import { listen } from '@tauri-apps/api/event'
import { DesktopUpdateCheck } from './desktop-update.js'
import QmplusLoginSettings from './QmplusLoginSettings.jsx'
import {uiFormat,uiText} from './ui-text.js'
import {useLanguageTransition} from './use-language-transition.js'
import {CourseDataOwner} from './course-data-owner.js'
import {assignmentDay,assignmentTime,courseActivityKey,courseDeadlineMomentGroups,deadlineMoment} from './course-domain.js'
import { calendarItem, calendarOptions, calendarShare } from './calendar-selection.js'
import ActivityEditor from './ActivityEditor.jsx'
import {
  ACTIVITY_STORAGE_KEY, activityEntry, calendarTimeLayout, changeActivity, clearActivities, MIN_ACTIVITY_HEIGHT,
  indexActivities, readActivities,
} from './personal-activities.js'
import { useCalendarSelection } from './use-calendar-selection.js'
import CalendarDeadlineMarkers from './CalendarDeadlineMarkers.jsx'
import { CalendarTimeAxis, CoursePeriodDetails, CoursePeriodMarks } from './CoursePeriods.jsx'
import {useCourseData} from './use-course-data.js'
import LanguageCompletionMark from './LanguageCompletionMark.jsx'
import {
  AlertTriangle,
  BellRing,
  Building2,
  BookOpen,
  CalendarDays,
  CalendarPlus,
  CalendarRange,
  CheckCircle2,
  ClipboardList,
  Cloud,
  CloudFog,
  CloudLightning,
  CloudRain,
  CloudSnow,
  Clock3,
  ChevronDown,
  ChevronLeft,
  ExternalLink,
  Home,
  HardDrive,
  Info,
  KeyRound,
  Loader2,
  MapPin,
  Code2,
  RefreshCw,
  Search,
  Settings,
  Share2,
  ShieldCheck,
  Star,
  Sun,
  TentTree,
  Trash2,
  Trophy,
  X,
} from 'lucide-react'
import {
  accountHasSavedPassword,
  applyCourseDeletions,
  courseEditRequest,
  dailyCourseNotificationTime,
  parseDailyCourseNotificationTime,
  reminderSettingsPayload,
  validCourseReminderMinutes,
  semesterSettingsPayload,
  addDays,
  buildCalendarDayMap,
  buildMiniMonthDays,
  buildMonthDays,
  builtInDeadlineSourcesEnabled,
  calendarDeadlineBorderKinds,
  calendarDeadlineBorderPriority,
  calendarDeadlinePublicMarkerKind,
  calendarDeadlineVisualKind,
  calendarSurfaceKey,
  calendarTransition,
  buildingsForCampus,
  calendarMonthExpansion,
  calendarMonthDragProgress,
  calendarMonthExpansionTarget,
  calendarWeekOfYear,
  calendarSwipeDirection,
  CALENDAR_END_HOUR,
  CALENDAR_START_HOUR,
  CALENDAR_VIEWS,
  CALENDAR_VISIBLE_MINUTES,
  CALENDAR_WEEKDAYS,
  contractTimestamp,
  courseTimeBounds,
  coursePeriodEnds,
  timelineBreakMinutes,
  courseTimeLabel,
  examTimeNote,
  academicTimelineHours,
  createScheduleLookup,
  dateFromString,
  deadlinePreheatPlan,
  DEFAULT_SETTINGS,
  desktopMonthGridMetrics,
  displayBuildingName,
  FALLBACK_SLOTS,
  fallbackHolidayItems,
  formatCalendarTitle,
  formatCourseDate,
  formatShortDate,
  formatTeachingWeek,
  favoriteDeadlineKey,
  indexFavoriteDeadlinesByDate,
  expandedMonthGridMetrics,
  getWeekState,
  hasCalendarItemType,
  isValidAccountScope,
  isValidTermId,
  isValidTermStartDate,
  localDateString,
  manualTermValidationError,
  suggestTermForDate,
  termMatchesCurrentPeriod,
  msUntilNextShanghaiMidnight,
  normalizeError,
  normalizeFavoriteDeadlines,
  nonHourlyCourseBoundaryMinutes,
  parseTimeMinutes,
  queuedCalendarPage,
  requestBody,
  resolvedUiLanguage,
  scheduleRequestTerm,
  savedCredentialSnapshot,
  savedSettingsToState,
  settingsWithScheduleTerm,
  settingsWithCredentialDraft,
  settingsToPayload,
  shanghaiDateString,
  slotsToRanges,
  startOfWeekMonday,
  startupSettingsToState,
  summarizeMonthEntries,
  yearCourseOpacity,
} from './planner-domain.js'
import QueryHub from './QueryHub.jsx'
import {bundledHolidayYears, createHolidayLoader, holidayYearsForView} from './holiday-calendar.js'
import {overlayLookup,readShared,writeShared,updateShared,SHARED_STORAGE_KEY} from './schedule-share.js'
import {ClassroomResults, ClassroomWeekdays, useRoomForecast, useTodayClassrooms} from './CampusQueries.jsx'
import {forecastMatch, matchesCampusWeather, pastClassroomSlots} from './campus-domain.js'
import CourseHub, { CalendarAssignmentCourseDetail } from './CourseHub.jsx'
import ColorThemeSettings, { useColorTheme } from './ColorThemeSettings.jsx'
import { colorThemeHeatmap, resolvedColorTheme } from './color-themes.js'
import SampleDataIndicator from './SampleDataIndicator.jsx'
import './App.css'
import uiCatalogs from './ui-catalogs.generated.json'
import { UI_LANGUAGES, uiDirection, uiDateLocale, localizedWeek } from './ui-languages.js'

const ScheduleSharing = lazy(() => import('./ScheduleSharing.jsx'))

const NAV_ITEMS = [
  { id: 'planner', label: '空教室', Icon: Home },
  { id: 'calendar', label: '教学日历', Icon: CalendarRange },
  { id: 'courses', label: '课程', Icon: BookOpen },
  { id: 'query', label: '查询', Icon: Search },
  { id: 'settings', label: '设置', Icon: Settings },
]

const EN_TEXT = Object.freeze({
  '课程': 'Courses',
  '考试': 'Exam',
  '考试详情': 'Exam details',
  '考试安排来自学校教务服务，不支持本地删除。': 'Exam arrangements come from the university academic service and cannot be deleted locally.',
  '课程详情': 'Course details',
  '关闭课程详情': 'Close course details',
  '选择删除范围': 'Choose deletion scope',
  '仅删除本次': 'Only this occurrence',
  '删除本学期整门课程': 'Entire course this semester',
  '确认删除本次': 'Delete this occurrence',
  '确认删除整门课程': 'Delete the entire course',
  '只移除所选日期、节次的这一次课程。': 'Remove only this course occurrence on the selected date and periods.',
  '移除这门课程本学期所有日期与节次。': 'Remove every occurrence of this course for the semester.',
  '只修改本机个人课表，可在设置中恢复；不修改学校数据、作业 DDL 或已经导出的系统日历。':
    'Only changes your local schedule and can be restored in Settings. School records, assignment deadlines, and previously exported calendar events are unchanged.',
  '已删除课程': 'Deleted courses',
  '恢复课程': 'Restore courses',
  '恢复': 'Restore',
  '本学期没有已删除课程。': 'No deleted courses this semester.',
  '整门课程': 'Entire course',
  '本次课程': 'This occurrence',
  '课程已变化，请重新选择。': 'The course has changed. Select it again.',
  '课程日期格式不正确。': 'The course date is invalid.',
  '操作失败，请重试。': 'The change could not be saved. Please try again.',
  '教学云平台密码': 'Teaching Cloud password',
  '填写能登录移动教务的密码，不一定与统一身份认证密码相同。部分账号的初始密码可能是 8 位出生日期（YYYYMMDD），请以本人实际设置为准。':
    'Enter the password that works for Mobile Academic Services. It may differ from your unified identity password. For some accounts, the initial password may be an eight-digit birth date (YYYYMMDD); use your actual current password.',
  '用于获取课程作业，通常填写统一身份认证密码。此项选填：未单独设置时，应用会沿用教务密码。':
    'Used for assignments, usually with your unified identity password. Optional: if left unset, the app uses your academic password.',
  '独立密码已安全保存，留空保持不变': 'Separate password is securely saved; leave blank to keep it',
  '未设置时使用教务密码': 'Uses the academic password when not set',
  '仅用于作业 DDL；与教务密码不同时填写，保存后生效。':
    'Only for assignment deadlines. Enter it if different from your academic password, then save.',
  '使用教务密码': 'Use academic password',
  '改用教务密码': 'Use academic password instead',
  '打开教学云平台': 'Open Teaching Cloud Platform',
  '保存后将清除独立密码并使用教务密码': 'Saving will remove the separate password and use the academic password',
  '空教室': 'Empty Classrooms',
  '教学日历': 'Teaching Calendar',
  '查询': 'Query',
  '设置': 'Settings',
  '联动查询': 'Linked Search',
  '应用导航': 'App navigation',
  '日历视图': 'Calendar view',
  '日': 'Day',
  '周': 'Week',
  '月': 'Month',
  '年': 'Year',
  '今天': 'Today',
  '上一段': 'Previous period',
  '下一段': 'Next period',
  '全天': 'All day',
  '全天日程': 'All-day events',
  '日视图全天日程': 'Day-view all-day events',
  '周视图全天日程': 'Week-view all-day events',
  '月视图全天日程': 'Month-view all-day events',
  '关闭全天日程': 'Close all-day events',
  '打开全天日程详情': 'Open all-day event details',
  '打开所选日期': 'Open selected date',
  '查看日': 'Day',
  '查看周': 'Week',
  '查看月': 'Month',
  '查询条件': 'Search options',
  '综合查询': 'Query Center',
  '查询类型': 'Query type',
  '班车查询': 'Shuttle buses',
  '重要事件': 'Important events',
  '打开综合查询': 'Open Query Center',
  '返回教学日历': 'Back to Teaching Calendar',
  '今日校区班车': 'Today’s campus shuttle',
  '西土城 ↔ 沙河': 'Xitucheng ↔ Shahe',
  '刷新班车信息': 'Refresh shuttle information',
  '正在读取最新班车信息…': 'Loading the latest shuttle schedule…',
  '数据暂时无法读取': 'Data is temporarily unavailable',
  '班车信息暂时无法读取。': 'Shuttle information is temporarily unavailable.',
  '重要事件暂时无法读取。': 'Important events are temporarily unavailable.',
  '重新加载': 'Reload',
  '上一份完整时刻表，仅供对照': 'Previous complete timetable; reference only',
  '当前执行': 'Currently active',
  '尚未开始': 'Not started',
  '历史时段': 'Past period',
  '时段待确认': 'Period unconfirmed',
  '等待班车通知': 'Waiting for a shuttle notice',
  '更新于': 'Updated',
  '后勤部原文': 'Logistics notice',
  '运行时段': 'Operating period',
  '时段': 'Period',
  '选择星期': 'Select weekday',
  '今': 'Now',
  '所选星期': 'Selected weekday',
  '已过发车时间': 'Departed',
  '下一班': 'Next shuttle',
  '计划班次': 'Scheduled',
  '当天暂无班车': 'No shuttle on this day',
  '今日没有生效的班车时刻表': 'No shuttle timetable is active today',
  '暂无可安全展示的结构化班次': 'No safely validated structured timetable is available',
  '第三方来源：北京邮电大学后勤部，经 Where To Study 服务端结构化整理；法定节假日及临时调整请以原文为准。': 'Third-party source: BUPT Logistics Department, structured by the Where To Study server. Check the original notice for holidays and temporary changes.',
  '公开活动与校内通知': 'Public events and school notices',
  '按截止时间查找重要事件': 'Find important events by deadline',
  '刷新重要事件': 'Refresh important events',
  '搜索赛事、会议、学校、方向…': 'Search events, conferences, schools, or fields…',
  '类型': 'Type',
  '全部类型': 'All types',
  '分类': 'Category',
  '全部分类': 'All categories',
  '来源': 'Source',
  '全部来源': 'All sources',
  '公开活动': 'Public events',
  '校内通知': 'School notices',
  '显示已结束': 'Show ended',
  '正在更新重要事件…': 'Updating important events…',
  '按 DDL 由近到远': 'Nearest deadlines first',
  '{count} 条结果': '{count} results',
  '最近节点': 'Nearest milestone',
  '学术会议': 'Academic conferences',
  '期刊专题': 'Journal special issues',
  '预推免': 'Pre-admission',
  '没有符合条件的重要事件': 'No important events match these filters',
  '继续加载重要事件': 'Loading more important events',
  '显示更多': 'Show more',
  '另有 {count} 条已收藏事件因当前筛选或来源变化未列出，可在收藏管理中查看。': '{count} additional favorites are hidden by the current filters or source changes. View them in Favorite Management.',
  '第三方来源：Contest DDL 与校内竞赛通知脚本；不包含课程作业 DDL，所有时间请以官方原文为准。': 'Third-party sources: Contest DDL and the school-notice extraction script. Assignment deadlines are excluded; verify all times against the official source.',
  '查询校区': 'Search campus',
  '正在获取当天空教室…': 'Loading today’s empty classrooms…',
  '获取空教室信息': 'Load empty classrooms',
  '数据源': 'Source',
  '当天课程': 'Today’s courses',
  '个人空闲节次': 'Free periods',
  '匹配教室': 'Matching rooms',
  '节次筛选': 'Period filters',
  '使用个人课表排除已有课程': 'Exclude occupied periods using my schedule',
  '选中空闲': 'Select free periods',
  '清空': 'Clear',
  '个人课表占用': 'Occupied by your schedule',
  '个人课程时间，已纳入筛选': 'Course period, included in filtering',
  '个人空闲，可筛选教室': 'Free period, available for classroom search',
  '未选择': 'None selected',
  '暂无课程': 'No courses',
  '教师未标注': 'Teacher unavailable',
  '地点未标注': 'Location unavailable',
  '教学楼': 'Teaching buildings',
  '暂无教学楼': 'No teaching buildings',
  '空教室结果': 'Empty classroom results',
  '未选择教学楼': 'Select a teaching building',
  '未选择节次': 'Select at least one period',
  '座位未知': 'Capacity unknown',
  '暂无匹配空教室': 'No matching empty classrooms',
  '获取/刷新个人课表': 'Load / refresh my schedule',
  '导入苹果日历': 'Import into Apple Calendar',
  '导入已收藏日程': 'Import favorite events',
  '收起月历': 'Collapse month',
  '展开月历': 'Expand month',
  '月历': 'Month calendar',
  '无课程': 'No courses',
  '当天没有课程': 'No courses today',
  '信息未标注': 'Details unavailable',
  '时间待定': 'Time TBD',
  '课程名称未标注': 'Course name unavailable',
  '课程作业 DDL': 'Assignment deadlines',
  '正在同步云课堂作业…': 'Syncing UCloud assignments…',
  '点击重试': 'Tap to retry',
  '当天没有课程作业截止': 'No assignment deadlines today',
  '第三方来源': 'Third-party source',
  '北京邮电大学云邮教学空间': 'BUPT UCloud',
  '竞赛与活动 DDL': 'Competition and event deadlines',
  '正在更新实时 DDL…': 'Updating live deadlines…',
  '当天没有已启用类型的报名或提交截止': 'No enabled registration or submission deadlines today',
  '学科竞赛': 'Academic competitions',
  '校内竞赛通知': 'School competition notices',
  '其它 DDL': 'Other deadlines',
  '夏令营': 'Summer camps',
  '黑客松': 'Hackathons',
  '自定义日程': 'Custom schedule',
  '自定义日程 HTTPS 地址': 'Custom schedule HTTPS URL',
  '自定义日程来源：': 'Custom schedule source: ',
  '自定义日程不符合 v1 接口规范。': 'The custom schedule does not conform to the v1 feed contract.',
  '自定义日程只允许不含凭据、片段或本地地址的公开 HTTPS URL。': 'Custom schedules require a public HTTPS URL without credentials, fragments, or local addresses.',
  '自定义日程地址缺少主机名。': 'The custom schedule URL has no host.',
  '自定义日程接口版本必须为 1。': 'The custom schedule feed version must be 1.',
  '自定义日程接口返回了不受信任的重定向。': 'The custom schedule feed returned an untrusted redirect.',
  '自定义日程更新时间格式不正确。': 'The custom schedule updated_at value is invalid.',
  '自定义日程条目超过 5000 项。': 'The custom schedule contains more than 5,000 items.',
  '自定义日程来源主页必须使用 HTTPS。': 'The custom schedule homepage must use HTTPS.',
  '自定义日程来源名称无效。': 'The custom schedule source name is invalid.',
  '自定义日程查询范围必须在 1 至 370 天内。': 'The custom schedule range must contain 1 to 370 days.',
  'DDL 数据响应过大。': 'The deadline response exceeds the size limit.',
  '从用户填写的 HTTPS JSON 接口获取日程；已收藏条目不受此开关影响。': 'Load events from a user-provided HTTPS JSON endpoint. Favorites are unaffected by this switch.',
  '收藏': 'Favorite',
  '取消收藏': 'Remove favorite',
  '收藏管理': 'Favorite management',
  '返回设置': 'Back to settings',
  '暂无收藏日程': 'No favorite schedules',
  '收藏会保存完整日程；来源关闭、请求失败或上游删除后仍会显示。': 'Favorites keep complete local snapshots and remain visible if a source is disabled, unavailable, or removes an item.',
  '校区天气': 'Campus weather',
  '今日与明日': 'Today and tomorrow',
  '正在更新天气…': 'Updating weather…',
  '今日': 'Today',
  '明日': 'Tomorrow',
  '降水': 'Precipitation',
  '数据：UAPI': 'Data: UAPI',
  '黄历信息': 'Chinese almanac',
  '正在查询…': 'Loading…',
  '农历': 'Lunar',
  '岁次': 'Year pillar',
  '月柱': 'Month pillar',
  '日柱': 'Day pillar',
  '宜：': 'Suitable: ',
  '忌：': 'Avoid: ',
  '暂无数据': 'No data',
  '民俗信息仅供参考 · 数据：': 'Folk information is for reference only · Data: ',
  '个人账号': 'Account',
  '学号': 'Student ID',
  '请输入教务学号': 'Enter your academic-system student ID',
  '教务密码': 'Academic-system password',
  '已安全保存，留空保持不变': 'Saved securely; leave blank to keep it',
  '输入后保存到系统凭据存储': 'Saved in the operating system credential store',
  '默认校区': 'Default campus',
  '保存设置': 'Save settings',
  '已保存': 'Saved',
  '学期设置': 'Term settings',
  '自动检测当前学期': 'Detect the current term automatically',
  '学期编号': 'Term ID',
  '第一周周一': 'Monday of week 1',
  '启动或获取/刷新课表后，会自动应用教务返回的学期与开学日期。': 'At launch or after a schedule refresh, the term and start date returned by the academic system are applied automatically.',
  '已关闭自动检测，将使用上方手动填写的学期信息。': 'Automatic detection is off; the term values above will be used.',
  '按当前日期填写': 'Suggest from today',
  '✓ 与当前学期一致': '✓ Matches the current term',
  '当前设置与检测结果不同': 'Current values differ from the detected term',
  '保存学期设置': 'Save term settings',
  '课程提醒': 'Course reminders',
  '每日课程摘要': 'Daily course summary',
  '提醒时间（北京时间）': 'Reminder time (Beijing time)',
  '保存提醒设置': 'Save reminder settings',
  '旧课程通知清理失败：': 'Could not remove previous course notifications: ',
  '课前提醒': 'Pre-class reminders',
  '默认提前 10 分钟；可添加多次提醒，与每日摘要分别开关。': 'Defaults to 10 minutes before class. Add multiple reminders independently of the daily summary.',
  '提醒次数': 'Reminders per class',
  '提前分钟': 'Minutes before class',
  '添加提醒': 'Add reminder',
  '删除提醒': 'Remove reminder',
  '请设置 1 至 5 次不重复的课前提醒，每次提前 1 至 1440 分钟。': 'Set 1–5 distinct reminders, each 1–1440 minutes before class.',
  '仅提醒有明确开始时间的课程及考试。关闭应用或休眠期间不能保证准时送达，已过期提醒不会补发。': 'Only classes and exams with a known start time are included. Delivery is not guaranteed while the app is closed or the computer sleeps; expired reminders are skipped.',
  '发送今日课程提醒失败：': 'Could not deliver today’s course reminder: ',
  '系统通知已关闭，请在 Windows 设置中允许本应用通知。': 'System notifications are disabled. Allow this app in Windows Settings.',
  '系统通知未开启，请在设置中重新开启课程提醒并允许通知。': 'Notifications are not allowed. Re-enable course reminders in Settings and allow notifications.',
  '提醒设置已保存': 'Reminder settings saved',
  '时间按北京时间（UTC+8）计算；保存后生效，应用需在后台运行。': 'Uses Beijing time (UTC+8). Save to apply; keep the app running in the background.',
  '仅在当天有课时发送；课表更新或账号变更后会自动重排。': 'Sent only on days with courses; rescheduled after account or schedule changes.',
  '生活信息与 DDL': 'Daily information and deadlines',
  '在空教室联动查询上方显示默认折叠的今日、明日天气。': 'Show a collapsed today/tomorrow weather card above linked classroom search.',
  '在月视图日期详情中显示农历、干支与宜忌。': 'Show lunar date, pillars, and suitable/avoid advice in month details.',
  '在统一 DDL 卡片中显示 Contest DDL 收录的公开学科竞赛截止日期。': 'Show public academic competition deadlines from Contest DDL.',
  '在统一 DDL 卡片中显示学术会议与期刊专题的投稿截止日期。': 'Show submission deadlines for academic conferences and journal special issues.',
  '由脚本从学校内部网站公开通知页提取整理，并在统一 DDL 卡片中显示。': 'Show notices extracted by script from public pages on the university’s internal website.',
  '在统一 DDL 卡片中显示夏令营截止日期。': 'Show summer-camp deadlines in the combined deadline card.',
  '在统一 DDL 卡片中显示黑客松截止日期。': 'Show hackathon deadlines in the combined deadline card.',
  '课程作业会随账号自动同步，不提供单独关闭开关。': 'Assignment deadlines sync automatically with your account and do not have a separate switch.',
  '天气、黄历、班车与 DDL 会标明第三方来源；学科竞赛、学术会议和脚本提取的校内通知由独立开关控制。': 'Weather, almanac, shuttle, and deadline views identify their third-party sources. Academic competitions, conferences, and script-extracted school notices have separate calendar switches.',
  '打开班车与重要事件查询': 'Open shuttle and important-event queries',
  '显示数据仅供参考，请以实际情况为准。': 'Displayed data is for reference only; rely on official information.',
  '本地数据': 'Local data',
  '清除已保存的教务账户与密码、个人课表、空教室、节假日缓存、自定义日程设置与收藏，并恢复本地设置。': 'Remove saved academic credentials, schedules, classroom and holiday caches, custom schedule settings, favorites, and reset local preferences.',
  '清除本地数据': 'Clear local data',
  '清除全部本地数据？': 'Clear all local data?',
  '将删除保存的账号、密码、个人课表、空教室缓存、自定义日程设置、收藏和其它设置。此操作无法撤销。': 'This removes saved credentials, schedules, classroom caches, custom schedule settings, favorites, and other settings. This cannot be undone.',
  '取消': 'Cancel',
  '确认清除': 'Clear now',
  '关于本应用': 'About',
  'Where To Study 是独立开发的非官方客户端，不由北京邮电大学运营，也不代表学校官方立场。': 'Where To Study is an independently developed, unofficial client. It is not operated by BUPT and does not represent the university.',
  '隐私说明': 'Privacy policy',
  'GitHub 项目': 'GitHub project',
  '界面语言': 'Interface language',
  '无法清除本地主题设置，请重试。': 'Could not clear local theme settings. Please try again.',
  '跟随系统': 'System default',
  '简体中文': 'Simplified Chinese',
  'English': 'English',
  '休': 'Off',
  '班': 'Work',
  '作': 'A',
  '赛': 'C',
  '已生成日历文件并打开苹果日历：': 'Calendar file created and opened in Apple Calendar: ',
  '没有可导入的收藏日程。': 'There are no favorite events to import.',
  '移动教务实时接口': 'Mobile academic system live API',
  'Jraaay 公共实时数据': 'Jraaay public live data',
  '微信教务实时接口': 'WeChat academic system live API',
  '数据参考提示': 'Data disclaimer',
  '校内竞赛通知由脚本从学校内部网站公开通知页提取整理，仅供参考。': 'School competition notices are extracted by script from public pages on the university’s internal website and are for reference only.',
  '备用：': 'Backup: ',
  '校内：': 'School: ',
  '竞赛通知 API': 'School notice API',
  '（本次已使用备用源）': ' (backup source used)',
  'UAPI 农历': 'UAPI Lunar Calendar',
  'Timeless 万年历': 'Timeless Calendar',
  '黄历宜忌': 'Almanac advice',
  '云课堂作业截止': 'UCloud assignment deadlines',
  '竞赛与活动截止': 'Competition and event deadlines',
  '请先在设置中保存教务账号和密码。': 'Save your academic-system account and password in Settings first.',
  '窗口已隐藏，应用仍在系统托盘运行。': 'The window is hidden; the app is still running in the system tray.',
})

const EN_TEXT_PREFIXES = Object.freeze({
  '自定义日程地址无效：': 'Invalid custom schedule URL: ',
  '无法创建自定义日程请求：': 'Unable to create the custom schedule request: ',
  '无法获取自定义日程：': 'Unable to load the custom schedule: ',
  '自定义日程接口返回错误：': 'The custom schedule endpoint returned an error: ',
  '自定义日程数据解析失败：': 'Unable to parse the custom schedule: ',
})

function translator(language) {
  return (text, values = {}) => {
    let template = text
    if (language !== 'zh-Hans') {
      template = uiCatalogs[language]?.[text] || EN_TEXT[text] || text
      if (template === text) {
        for (const [prefix, translated] of Object.entries(EN_TEXT_PREFIXES)) {
          if (text.startsWith(prefix)) {
            template = translated + text.slice(prefix.length)
            break
          }
        }
      }
    }
    return Object.entries(values).reduce(
      (result, [key, value]) => result.replaceAll(`{${key}}`, String(value)),
      template,
    )
  }
}

const BROWSER_PREVIEW_ENABLED = import.meta.env.DEV
const PROJECT_URL = 'https://github.com/Nemoyuzx/where_to_study'
const DEADLINE_PREFETCH_RETRY_MS = 30 * 1000
const DEADLINE_SOURCE_REFRESH_MS = 5 * 60 * 1000 + 1000
const FAVORITE_DEADLINES_STORAGE_KEY = 'where-to-study.favorite-deadlines.v1'
const PRIVACY_POLICY_URL = 'https://github.com/Nemoyuzx/where_to_study/blob/main/PRIVACY.md'
const DESKTOP_UPDATE_STATUS_KEYS = {
  checking: '正在检查更新…',
  current: '已是最新版本',
  error: '暂时无法检查更新',
}

function focusDesktopUpdateSettings(section) {
  section.focus({ preventScroll: true })
  section.scrollIntoView({ block: 'start', behavior: 'instant' })
}

function desktopUpdateIsForeground() {
  return document.visibilityState === 'visible' && document.hasFocus()
}

function loadFavoriteDeadlines() {
  try {
    return normalizeFavoriteDeadlines(JSON.parse(window.localStorage.getItem(
      FAVORITE_DEADLINES_STORAGE_KEY,
    ) || '[]'))
  } catch {
    return []
  }
}
const PRIVACY_SECTIONS = [
  {
    title: '成绩与考试安排 / Grades and exam arrangements',
    body: '主动进入成绩查询时，应用使用教务密码直接通过 HTTPS 读取学校的学期、成绩与绩点；成绩仅在内存短期保留，切换账号或清除数据后失效，不写入磁盘、不上传至本应用或第三方代理。课表刷新会在同次登录中读取考试安排，并与原始课表一同按账号和学期在本机缓存。考试按实际日期和时间展示，覆盖冲突的单次课程，不修改学校记录。\n\nOpening Grades uses the academic password over HTTPS directly with the university service for semesters, grades and GPA. Grade results are kept briefly in memory, invalidated on account changes or clearing data, and never saved to disk or sent to this app’s server or a third-party proxy. Timetable refresh also retrieves exam arrangements in the same login and caches them locally by account and semester. Exams use their actual date and time and replace only conflicting course occurrences on screen; university records are not modified.',
  },
  {
    title: '账户与教务请求 / Account and academic requests',
    body: '学号和密码保存在操作系统的受保护凭据存储中。保存有效凭据且开启自动学期检测后，启动时会自动刷新一次个人课表，用于校验学期号和第一周周一。你主动获取课表或作业时，应用会按对应用途通过 HTTPS 使用凭据。课表请求发送到 jwglweixin.bupt.edu.cn；已保存教务凭据时，当天空教室也优先查询该教务接口。平台允许时还可能自动刷新当天空教室。维护者无法读取凭据，设置接口也不会返回密码。\n\nCredentials stay in protected OS storage. With valid saved credentials and automatic term detection enabled, the app refreshes the personal schedule once at launch to verify the term identifier and first Monday. The app uses credentials over HTTPS for schedules or assignments you request. Schedule requests go to jwglweixin.bupt.edu.cn, which is also the first source for today’s classroom availability when academic credentials are saved. Supported platforms may refresh today’s classrooms automatically. The maintainer cannot read credentials, and settings APIs never return a password.',
  },
  {
    title: '本地数据 / Local data',
    body: '课表、空教室、校区、学期和功能开关缓存在设备上；收藏会把完整日程快照保存在本机，不上传或跨设备同步。受支持系统上的课程小组件只读取本地课表快照。“清除本地数据”会移除凭据、缓存、收藏、偏好和应用管理的提醒。\n\nSchedules, classroom results, campus, term, and preferences are cached locally. Favorites store complete event snapshots on this device and are neither uploaded nor synchronized. Course widgets on supported systems read only a local schedule snapshot. “Clear local data” removes credentials, caches, favorites, preferences, and app-managed reminders.',
  },
  {
    title: '节假日数据 / Holiday data',
    body: '应用通过 unpkg 按年自动更新 holiday-calendar 的中国节假日和调休数据。请求仅含 CN 和年份。Android 已获日历读取权限时，优先采用系统中国节假日日历中明确的休息日和补班日，缺失日期由年度数据补充。日历内容仅在本机处理。\n\nThe app automatically updates China’s public holiday and adjusted workday data by year from holiday-calendar via unpkg. Requests contain only CN and the year. If calendar read access is already granted on Android, the app gives priority to days off and make-up workdays explicitly marked in the system’s Chinese holiday calendar. The annual data fills any missing dates. Calendar contents are processed only on the device.',
  },
  {
    title: '课表分享 / Schedule sharing',
    body: '课表码只含所选普通课程的课程名、教师、地点、学期起始日期、周次和节次。混选考试、作业截止或自定义日程时，仅生成日期、时间、类型和标题的文字清单。文本与二维码为明文，发送前请核对内容。仅在你主动粘贴或导入时读取分享内容。预览确认后，好友课表独立保存在本机，可单独删除，也会随清除本地数据一起移除。\n\nSchedule codes contain only selected classes, including names, teachers, locations, term start, weeks and periods. Selections including exams, assignment deadlines or custom events produce a plain text list of dates, times, types and titles. Text and QR codes are readable by recipients. Check the contents before sending. Shared data is read only when you paste or import it. After you confirm the preview, the schedule is stored separately on this device. Delete it individually or clear local data to remove it.',
  },
  {
    title: '校园公开查询 / Public campus queries',
    body: '未保存教务凭据，或当天教务空教室查询失败时，应用从 where-to-study.cn/api/classrooms 获取当天数据。服务时间和空教室预测也来自该网站。预测请求只包含校区和日期。公开请求不发送账号、密码或课表，个人课表仅在本机筛选。营业状态与历史预测仅供参考。\n\nWhen academic credentials are unavailable or the academic classroom request fails, the app retrieves today’s availability from where-to-study.cn/api/classrooms. Service hours and classroom forecasts also come from this website. Forecast requests contain only campus and date. Public requests send no account, password or schedule. Timetable filtering runs on this device. Opening status and historical estimates are for reference only.',
  },
  {
    title: '天气、黄历与公开活动 / Weather, almanac, and public events',
    body: 'UAPI 按所选校区对应行政区提供天气与基础黄历，不读取 GPS；Timeless 可补充宜忌。Contest DDL 提供竞赛、会议、期刊专题、夏令营、预推免和黑客松，校内竞赛通知由服务器脚本从学校内部网站公开通知页提取整理。班车查询从 where-to-study.cn 读取后勤部公开通知的结构化结果，不发送账号、课表或位置。用户还可选择公开 HTTPS JSON 自定义日程源；请求不附带个人数据，客户端拒绝含凭据、回环/私网字面量或重定向的地址并限制响应大小。各类别均有独立开关，所有显示数据仅供参考。\n\nUAPI provides district-level campus weather and base almanac data without GPS; Timeless may add advice. Contest DDL provides competitions, conferences, journal special issues, summer camps, pre-admission events, and hackathons. School notices are extracted by a server-side script from public pages on the university’s internal website. Shuttle queries read structured public Logistics Department notices from where-to-study.cn and send no account, schedule, or location data. Users may also select a public HTTPS JSON custom feed. Requests contain no personal data; credential-bearing, loopback/private literal, redirecting, and oversized endpoints are rejected. Each category has its own switch, and displayed data is for reference only.',
  },
  {
    title: '公开竞赛数据备份 / Public contest data backups',
    body: '应用比较 GitHub 主源与 https://where-to-study.cn/contest-ddl/data/competitions.json 镜像的有效 generated_at，镜像更新时使用镜像；两者都不可用时才访问原 contest-events API。请求为不带账号、密码、Cookie、令牌、课表或作业的固定 HTTPS GET，拒绝重定向并限制响应大小。\n\nThe app compares valid generated_at timestamps from the GitHub source and the fixed mirror at https://where-to-study.cn/contest-ddl/data/competitions.json, choosing the mirror when newer. The existing contest-events API is used only if both static sources fail. Fixed HTTPS GET requests contain no credentials, cookies, tokens, schedules, or assignments, reject redirects, and enforce size limits.',
  },
  {
    title: '云课堂作业 / UCloud assignments',
    body: '密码仅通过 HTTPS 提交给 auth.bupt.edu.cn，一次性票据换取仅在内存中的令牌后，从 apiucloud.bupt.edu.cn 读取课程和作业。应用不读取系统浏览器 Cookie，不向教学云数据接口发送密码，不把票据、Cookie、令牌、密码或密码摘要写入业务缓存。课程目录、教师姓名、作业标题、提交状态与截止时间等有界业务 DTO 可在应用私有区跨重启保存；它们绑定已保存账号的随机作用域及独立 owner epoch，不含学号或登录资料。启动先展示带原读取时间的缓存，再通过同一 owner 的共享请求在后台更新课程和作业；失败保留并标记此前数据，不声称它是新结果。更换账号、实际教学云凭据变更或清除本地数据会先撤销旧 owner，再清除其业务缓存，迟到响应不能写回旧资料。缓存超过 512 KiB 或写入失败时，本次合法结果仍可显示，但不覆盖上次成功磁盘缓存，并提示重启后可能显示旧结果。\n\nThe password is sent only to auth.bupt.edu.cn over HTTPS. A one-time ticket obtains an in-memory token used to read courses and assignments from apiucloud.bupt.edu.cn. System-browser cookies are not read, passwords are not sent to the Teaching Cloud data API, and tickets, cookies, tokens, passwords or password digests are never written into business caches. Bounded course directories, teacher names, assignment titles, submission states and deadlines may persist across restarts in app-private storage, bound to the saved account via an opaque scope and separate owner epoch, not an account number or sign-in record. Startup shows the original cache timestamp before one shared owner refreshes courses and assignments in the background. Failures retain labelled previous data rather than claim a new result. Account changes, actual Teaching Cloud credential changes and local-data clearing revoke the old owner before clearing its business cache; late results cannot restore it. A result exceeding the 512 KiB persistence limit or a failed write remains displayable without replacing the last-good disk cache, with a warning that a restart may show older data.',
  },
  {
    title: 'QMplus 独立连接 / Independent QMplus connection',
    body: 'QMplus 与北邮账号独立，使用应用自己的隔离官方网页会话，不读取系统浏览器 Cookie，也不复用北邮密码。首次使用时预选保存及自动填写；只有你点击安全保存，且本机安全记录写入并验证成功后，才按你的选择授权自动填写。Windows Credential Manager、Linux Secret Service 或 macOS Keychain 保存登录资料，无安全存储时不退回明文；已有的关闭选择会保留。自动登录仅处理已核验的官方 Microsoft 主文档，精确匹配已保存账号后选择账号、填写账号和密码，并在已核验的“保持登录”页面继续，各步骤在同次连接中最多尝试一次。登录与同步在后台进行，仅检测到验证码或 MFA 且应用在前台时自动显示官方窗口；未知页面、错误、风险、协议及其他未核验确认会暂停，可由你选择“手动继续”。应用不代填验证码或绕过 MFA。Windows／Linux 使用应用私有的专用持久 WebEngine 目录，macOS 14 及以上使用独立命名的持久 WebKit 区，更旧 macOS 使用 incognito。Cookie 和网页存储由系统引擎在本机管理，不导出到普通设置、业务快照、日志或本项目服务器；不改变官方有效期或 MFA 策略，不保证永久登录或免 MFA。旧 incognito 会话不导出或迁移，新持久区首次使用需重新完成官方登录。经再次核验，同一已授权安全记录及相同密码的重复保存可保留会话，不解除待清理屏障。更换资料、退出或清除时先持久记录清理意图并撤销旧连接；Windows／Linux 已用目录须真正重启进程后确认删除，macOS 命名区须确认引擎删除完成或标识已不存在，才可使用新网页区；安全保存新资料不代表旧 Cookie 已删除，任何清理或状态保存失败均会提示。关闭“启用 QMplus”只暂停连接和同步，保留 Cookie、已保存资料及课程缓存；关闭自动填写撤销授权，删除资料或退出并清除会移除相应独立安全记录，失败不声称已删除。只读同步仅获取名称去空白后以大写 EBU 或 BBC 开头的课程及已发布 Assignment／Quiz，不请求 QMplus 日历或 Timeline，不开始测验、提交作业或访问答案。验证后的有界业务 DTO 可在应用私有区跨重启缓存，只绑定随机 profile 标识，不含账号、密码、Cookie、sesskey、认证令牌或完整 HTML。开启 QMplus 时先展示带原时间的缓存，再尝试有界后台更新：复用有效官方会话，按已保存的授权继续已核验的 SSO 步骤。验证码或 MFA 由你完成后，同次连接继续同步；应用进入系统后台时暂停凭据注入，回到前台仍保留原有步骤次数限制。未知页面、错误或超时会保留缓存并暂停自动流程，须主动选择手动继续。真实部分失败保留明确标注的已核实或此前资料。更换身份或清除时，旧 profile 的业务缓存同样失效并清除。密码不进入业务快照、日志、剪贴板、通知或小组件；不使用第三方 Worker，不向本项目服务器上传身份或课程。官方服务按其政策处理你提交的登录信息和网络元数据。\n\nQMplus uses an app-owned isolated official session independent of BUPT credentials, never system-browser cookies or BUPT passwords. Saving and autofill are initially selected, but credentials are saved only when you click secure save. Autofill is authorized according to your selection only after the local secure record is written and verified. Storage uses Windows Credential Manager, Linux Secret Service or macOS Keychain without plaintext fallback; an existing Off choice is retained. Automatic sign-in only handles verified official Microsoft main documents: it selects the exact saved account, fills verified username/password forms and continues through a verified stay-signed-in prompt, with each step attempted at most once per connection. Sign-in and sync run in the background. Only detected CAPTCHA or MFA opens the official window automatically while the app is in the foreground. Unknown pages, errors, risk, terms and other unverified prompts pause for you to choose Continue manually. The app never fills CAPTCHA or bypasses MFA. Windows/Linux use dedicated app-private persistent WebEngine directories; macOS 14+ uses a named persistent WebKit store, older macOS incognito. The engine manages cookies and web storage locally without exporting them into ordinary settings, business snapshots, logs or the project server. Official expiry and MFA rules are unchanged; permanent sign-in or MFA exemption is not guaranteed. Old incognito sessions are not exported or migrated; the new store requires a fresh official sign-in. Revalidating the same authorized secure record and password may preserve a resaved session, never bypass pending cleanup. Replacement, logout or clearing first persists cleanup intent and retires the old connection. Used Windows/Linux directories require a genuine restart and confirmed deletion; macOS named stores require confirmed removal or an absent identifier. Saving new credentials is not proof of old-cookie deletion; cleanup or metadata-write failures are reported. Feature Off retains cookies, credentials and course cache while pausing connection/sync. Autofill Off revokes authorization; credential deletion or disconnect-and-clear removes the separate secure record, with failures not claimed as successful deletion. Read-only sync retrieves courses whose trimmed names begin with uppercase EBU or BBC, plus published Assignment/Quiz information, never QMplus calendar/Timeline, quiz attempts, submissions or answers. Validated bounded business DTOs may persist in app-private storage across restarts, bound only to an opaque profile ID and excluding accounts, passwords, cookies, session keys, authentication tokens and full HTML. With QMplus enabled, startup shows the original cache timestamp before a bounded background refresh: a valid official session is reused, or verified SSO steps continue under the saved authorization. After you complete CAPTCHA or MFA, the same connection continues syncing. Moving the app into the system background pauses credential injection; returning to the foreground retains the existing attempt limits. Unknown pages, errors or timeout retain the cache and pause automation until you explicitly continue manually. Genuine partial failures retain clearly labelled verified or prior data. Identity replacement or clearing also invalidates and clears the old-profile business cache. Passwords never enter business snapshots, logs, clipboard, notifications or widgets. No third-party Worker or project server receives identity or course data. Official services process submitted sign-in information and network metadata under their policies.',
  },
  {
    title: '系统日历、通知与小组件 / Calendar, notifications, and widgets',
    body: '只有在你主动操作并授予权限后，应用才会写入系统日历或安排本地课程通知；只管理带 Where To Study 标记的事件。课程小组件只在支持的平台提供。相关数据不上传给维护者。\n\nCalendar writes and local course notifications require your action and permission, and only marked events are managed. Course widgets exist only on supported platforms. This data is not uploaded to the maintainer.',
  },
  {
    title: '桌面版本更新 / Desktop updates',
    body: 'Windows 和 Linux 安装版默认在打开应用或回到前台时每天最多自动检查一次版本。应用仅从 where-to-study.cn/api/releases/latest 读取公开版本信息，请求不含账号、Cookie、课表或设备标识。你可在「关于本应用」关闭自动检查或手动检查。更新说明链接需要主动打开。\n\nWindows and Linux installations check for updates at most once every 24 hours by default when you open or return to the app. The app retrieves only public release information from where-to-study.cn/api/releases/latest, without credentials, cookies, schedules, or device identifiers. Use About to disable automatic checks or check manually. Release links open when you select them.',
  },
  {
    title: '不收集的数据与第三方元数据 / Data not collected and third-party metadata',
    body: '项目提供校园公开数据和应用版本信息，不提供用户账户、云端同步、广告、分析或行为跟踪服务，也不收集 GPS、联系人、广告标识符、诊断或使用行为。公开接口和所连接的第三方服务可能按各自政策处理 IP 和请求时间等普通网络元数据。\n\nThe project provides public campus data and app release information. It provides no user accounts, cloud synchronization, advertising, analytics, or behavioral tracking and collects no GPS, contacts, advertising identifiers, diagnostics, or usage behavior. Public endpoints and connected third parties may process ordinary network metadata under their own policies.',
  },
  {
    title: '保留与删除 / Retention and deletion',
    body: '凭据与缓存保留在设备上，直到被替换、清除或随卸载移除；清除本地数据不会删除学校或第三方持有的记录。\n\nCredentials and caches stay on your device until replaced, cleared, or removed with the app. Clearing local data does not delete records held by BUPT or third parties.',
  },
  {
    title: '安全与联系 / Security and contact',
    body: '请按 SECURITY.md 报告安全问题；隐私问题可在 GitHub 提交不含敏感信息的 Issue。请勿公开账号、密码、令牌、个人课表或其他敏感数据。\n\nFollow SECURITY.md for security reports. Privacy questions may be opened as non-sensitive GitHub issues. Never publish accounts, passwords, tokens, personal schedules, or other sensitive data.',
  },
]

function PrivacyPolicyDialog({ onClose }) {
  const closeButtonRef = useRef(null)
  const dialogRef = useRef(null)
  const onCloseRef = useRef(onClose)
  onCloseRef.current = onClose

  useEffect(() => {
    const closeOnEscape = (event) => {
      if (event.key === 'Escape') onCloseRef.current()
    }
    const trapFocus = (event) => {
      // Keep keyboard focus inside the dialog (Windows Tab navigation).
      if (event.key !== 'Tab' || !dialogRef.current) return
      const focusable = dialogRef.current.querySelectorAll(
        'button, [href], input, select, textarea, [tabindex]:not([tabindex="-1"])',
      )
      if (!focusable.length) return
      const first = focusable[0]
      const last = focusable[focusable.length - 1]
      if (event.shiftKey && document.activeElement === first) {
        event.preventDefault()
        last.focus()
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault()
        first.focus()
      }
    }
    window.addEventListener('keydown', closeOnEscape)
    window.addEventListener('keydown', trapFocus)
    closeButtonRef.current?.focus()
    return () => {
      window.removeEventListener('keydown', closeOnEscape)
      window.removeEventListener('keydown', trapFocus)
    }
  }, [])

  return (
    <div
      className="privacy-dialog-backdrop"
      onMouseDown={(event) => {
        if (event.button !== 0) return
        if (event.target === event.currentTarget) onClose()
      }}
    >
      <section
        ref={dialogRef}
        className="privacy-dialog"
        role="dialog"
        aria-modal="true"
        aria-labelledby="privacy-dialog-title"
      >
        <header className="privacy-dialog-header">
          <div>
            <p className="eyebrow">Where To Study</p>
            <h2 id="privacy-dialog-title">隐私声明 / Privacy Policy</h2>
            <span>生效日期 / Effective date: 2026-10-05</span>
          </div>
          <button ref={closeButtonRef} type="button" onClick={onClose} aria-label="关闭隐私声明" title="关闭">
            <X size={20} />
          </button>
        </header>

        <div className="privacy-dialog-body">
          <p>Where To Study 是用于查看北京邮电大学个人课表、空教室及相关学习信息的独立非官方客户端，不由学校运营，也不代表学校官方立场。<br /><br />Where To Study is an independent, unofficial client for BUPT schedules, empty classrooms, and related study information. It is not operated by or affiliated with BUPT.</p>
          {PRIVACY_SECTIONS.map((section) => (
            <section key={section.title}>
              <h3>{section.title}</h3>
              {section.body.split('\n\n').map((paragraph) => <p key={paragraph}>{paragraph}</p>)}
            </section>
          ))}
        </div>

        <footer className="privacy-dialog-footer">
          <a href={PRIVACY_POLICY_URL} target="_blank" rel="noreferrer">
            在 GitHub 查看完整声明 / Full policy on GitHub
            <ExternalLink size={16} />
          </a>
        </footer>
      </section>
    </div>
  )
}

function hasTauriRuntime() {
  return typeof window !== 'undefined' && Boolean(window.__TAURI_INTERNALS__?.invoke)
}

function isBrowserPreview() {
  return BROWSER_PREVIEW_ENABLED && !hasTauriRuntime()
}

function browserPreviewSchedule(termId = '2026-2027-1', termStartDate = '2026-08-31') {
  const everyWeek = Array.from({ length: 18 }, (_, index) => index + 1)
  const examDemo = BROWSER_PREVIEW_ENABLED && new URLSearchParams(window.location.search).get('academic-demo') === '1'
  return {
    term_id: termId,
    term_start_date: termStartDate,
    fetched_at: contractTimestamp(),
    courses: [
      { id: 'preview-course-1', name: '计算机网络', teacher: '张老师', room: '教3-201', week_text: '1-18', week_numbers: everyWeek, exam_week_numbers: [], weekday: 1, start_slot: 0, end_slot: 1, section_text: '1-2节', time_range: '08:00-09:35' },
      { id: 'preview-course-2', name: '数据库系统', teacher: '李老师', room: '主楼-301', week_text: '1-18', week_numbers: examDemo ? everyWeek.filter(week => week !== 2) : everyWeek, exam_week_numbers: [], weekday: 2, start_slot: 2, end_slot: 3, section_text: '3-4节', time_range: '09:50-11:25' },
      { id: 'preview-course-3', name: '人工智能导论', teacher: '王老师', room: '教2-401', week_text: '1-18', week_numbers: everyWeek, exam_week_numbers: [], weekday: 3, start_slot: 5, end_slot: 6, section_text: '6-7节', time_range: '13:00-14:35' },
      { id: 'preview-course-4', name: '软件工程', teacher: '赵老师', room: '教4-101', week_text: '1-18', week_numbers: everyWeek, exam_week_numbers: [], weekday: 4, start_slot: 7, end_slot: 8, section_text: '8-9节', time_range: '14:45-16:20' },
      ...(examDemo ? [
        { id: 'preview-exam-1', name: '示例考试 / Demo exam', room: '示例考场', teacher: '', event_kind: 'exam', event_date: addDays(termStartDate, 8), start_time: '10:07', end_time: '11:43', time_range: '10:07-11:43', section_text: '示例座位 01', week_numbers: [], weekday: 2, start_slot: 2, end_slot: 4 },
        { id: 'preview-exam-2', name: '待定考试 / Pending demo exam', room: '', teacher: '', event_kind: 'exam', event_date: addDays(termStartDate, 8), start_time: '', end_time: '', time_range: '无时间', section_text: '', week_numbers: [], weekday: 2, start_slot: 0, end_slot: 0 },
      ] : []),
    ],
  }
}

function browserPreviewClassrooms(targetDate = shanghaiDateString()) {
  const rooms = [
    ['教1-101', '教1', '101', 80, [0, 1, 2, 3, 4, 5, 6, 7]],
    ['教1-203', '教1', '203', 60, [0, 1, 4, 5, 8, 9, 10, 11]],
    ['教2-301', '教2', '301', 120, [2, 3, 4, 5, 6, 7, 8, 9]],
    ['教2-405', '教2', '405', 45, [0, 1, 2, 3, 8, 9, 10, 11]],
    ['教3-201', '教3', '201', 90, [4, 5, 6, 7, 10, 11, 12, 13]],
    ['教3-406', '教3', '406', 36, [0, 1, 2, 3, 4, 5, 12, 13]],
    ['教4-101', '教4', '101', 72, [2, 3, 6, 7, 8, 9, 10, 11]],
    ['主楼-301', '主楼', '301', 150, [0, 1, 4, 5, 6, 7, 12, 13]],
  ].map(([id, building, room, size, availableSlots]) => ({
    id,
    name: id,
    building,
    room,
    size,
    available_slots: availableSlots,
  }))
  return {
    cache_version: 2,
    target_date: targetDate,
    fetched_at: contractTimestamp(),
    realtime: true,
    provider: 'browser-preview',
    campuses: [
      { campus_id: '01', campus_name: '西土城', target_date: targetDate, fetched_at: contractTimestamp(), realtime: true, provider: 'browser-preview', rooms },
      { campus_id: '04', campus_name: '沙河', target_date: targetDate, fetched_at: contractTimestamp(), realtime: true, provider: 'browser-preview', rooms: [] },
    ],
  }
}

let browserPreviewCourseRules = []
let browserPreviewRawSchedule = browserPreviewSchedule()
let browserPreviewSavedSettings = null
function previewCourseEdits() {
  const account = browserPreviewSavedSettings?.account || 'browser-preview'
  const deletions = browserPreviewCourseRules.filter((rule) => rule.account === account)
  return { schedule: applyCourseDeletions(browserPreviewRawSchedule, deletions), deletions }
}

function browserPreviewCommand(name, payload = {}) {
  const year = payload.year || new Date().getFullYear()
  if (name === 'get_campus_service_hours' || name === 'get_classroom_forecast') {
    return import('./campus-preview.js').then(({campusPreview}) => campusPreview(name, payload))
  }
  if (name === 'get_metadata') {
    return {
      campuses: [{ id: '01', name: '西土城' }, { id: '04', name: '沙河' }],
      slots: FALLBACK_SLOTS,
      default_term_id: DEFAULT_SETTINGS.termId,
      default_term_start_date: DEFAULT_SETTINGS.termStartDate,
      supports_calendar_import: false,
    }
  }
  if (name === 'fetch_course_list') {
    const courses=[{id:'demo-course',name:'示例本学期课程（非实时数据）',teacher_names:['示例教师'],url:'https://ucloud.bupt.edu.cn/uclass/index.html#/student/homePage'}]
    return payload.catalogue?{courses,assignments:browserPreviewCommand('fetch_assignment_list'),fetched_at:new Date().toISOString(),cache_warning:false}:courses
  }
  if (name === 'load_qmplus') return null
  if (name === 'connect_qmplus') throw new Error('请使用原生客户端的官方 QMplus 登录窗口。')
  if (name === 'disconnect_qmplus') return null
  if (name === 'load_saved_settings') {
    if (browserPreviewSavedSettings) return browserPreviewSavedSettings
    return {
      account: DEFAULT_SETTINGS.account,
      has_saved_password: false,
      term_id: DEFAULT_SETTINGS.termId,
      term_start_date: DEFAULT_SETTINGS.termStartDate,
      campus_id: DEFAULT_SETTINGS.campusId,
      default_min_seats: DEFAULT_SETTINGS.defaultMinSeats,
      ui_language: DEFAULT_SETTINGS.uiLanguage,
      daily_course_notifications_enabled: DEFAULT_SETTINGS.dailyCourseNotificationsEnabled,
      daily_course_notification_minutes: DEFAULT_SETTINGS.dailyCourseNotificationMinutes,
      course_reminders_enabled: DEFAULT_SETTINGS.courseRemindersEnabled,
      course_reminder_minutes: DEFAULT_SETTINGS.courseReminderMinutes,
      automatic_term_detection_enabled: DEFAULT_SETTINGS.automaticTermDetectionEnabled,
      weather_enabled: DEFAULT_SETTINGS.weatherEnabled,
      qmplus_enabled: DEFAULT_SETTINGS.qmplusEnabled,
      almanac_enabled: DEFAULT_SETTINGS.almanacEnabled,
      competition_deadlines_enabled: DEFAULT_SETTINGS.competitionDeadlinesEnabled,
      conference_deadlines_enabled: DEFAULT_SETTINGS.conferenceDeadlinesEnabled,
      school_contest_notices_enabled: DEFAULT_SETTINGS.schoolContestNoticesEnabled,
      summer_camp_deadlines_enabled: DEFAULT_SETTINGS.summerCampDeadlinesEnabled,
      hackathon_deadlines_enabled: DEFAULT_SETTINGS.hackathonDeadlinesEnabled,
      custom_deadlines_enabled: DEFAULT_SETTINGS.customDeadlinesEnabled,
      custom_deadlines_url: DEFAULT_SETTINGS.customDeadlinesUrl,
    }
  }
  if (name === 'save_saved_settings') {
    if (payload.automatic_term_detection_enabled === false) {
      const validationError = manualTermValidationError(payload.term_id, payload.term_start_date)
      if (validationError) throw new Error(validationError)
    }
    const sameAccount = browserPreviewSavedSettings?.account === String(payload.account || '').trim()
    browserPreviewSavedSettings = {
      account: payload.account || '',
      has_saved_password: Boolean(payload.password || (sameAccount && browserPreviewSavedSettings?.has_saved_password)),
      has_saved_teaching_cloud_password: !payload.clear_teaching_cloud_password && Boolean(
        payload.teaching_cloud_password || (sameAccount && browserPreviewSavedSettings?.has_saved_teaching_cloud_password)),
      term_id: payload.term_id || DEFAULT_SETTINGS.termId,
      term_start_date: payload.term_start_date || DEFAULT_SETTINGS.termStartDate,
      campus_id: payload.campus_id || DEFAULT_SETTINGS.campusId,
      default_min_seats: Number(payload.default_min_seats) || 0,
      ui_language: payload.ui_language || 'system',
      daily_course_notifications_enabled: Boolean(payload.daily_course_notifications_enabled),
      daily_course_notification_minutes: payload.daily_course_notification_minutes,
      course_reminders_enabled: Boolean(payload.course_reminders_enabled),
      course_reminder_minutes: payload.course_reminder_minutes,
      automatic_term_detection_enabled: Boolean(payload.automatic_term_detection_enabled),
      weather_enabled: Boolean(payload.weather_enabled),
      qmplus_enabled: Boolean(browserPreviewSavedSettings?.qmplus_enabled),
      almanac_enabled: Boolean(payload.almanac_enabled),
      competition_deadlines_enabled: Boolean(payload.competition_deadlines_enabled),
      conference_deadlines_enabled: Boolean(payload.conference_deadlines_enabled),
      school_contest_notices_enabled: Boolean(payload.school_contest_notices_enabled),
      summer_camp_deadlines_enabled: Boolean(payload.summer_camp_deadlines_enabled),
      hackathon_deadlines_enabled: Boolean(payload.hackathon_deadlines_enabled),
      custom_deadlines_enabled: Boolean(payload.custom_deadlines_enabled),
      custom_deadlines_url: String(payload.custom_deadlines_url || '').trim(),
    }
    return browserPreviewSavedSettings
  }
  if (name === 'set_qmplus_enabled') {
    browserPreviewSavedSettings = { ...browserPreviewCommand('load_saved_settings'), qmplus_enabled: Boolean(payload.enabled) }
    return browserPreviewSavedSettings
  }
  if (name === 'load_saved_schedule' || name === 'load_saved_schedule_for_scope') return previewCourseEdits().schedule
  if (name === 'delete_schedule_course') {
    const course = browserPreviewRawSchedule.courses.find((course) => course.id === payload.course_id)
    if (!course) throw new Error('课程已变化，请重新选择。')
    browserPreviewCourseRules.push({ ...course, account: payload.account, term_id: payload.term_id, date: payload.date || null, id: `preview-edit-${Date.now()}` })
    return previewCourseEdits()
  }
  if (name === 'restore_schedule_course') {
    browserPreviewCourseRules = browserPreviewCourseRules.filter((rule) => rule.id !== payload.course_id)
    return previewCourseEdits()
  }
  if (name === 'load_course_deletions') return previewCourseEdits()
  if (name === 'load_saved_classrooms' || name === 'load_saved_classrooms_for_scope') return browserPreviewClassrooms()
  if (name === 'fetch_holidays') {
    return {
      year,
      source: 'browser-preview',
      fetched_at: contractTimestamp(),
      items: fallbackHolidayItems(year),
    }
  }
  if (name === 'fetch_classrooms') {
    return browserPreviewClassrooms(payload.target_date)
  }
  if (name === 'fetch_schedule') {
    const automaticTerm = payload.automatic_term_detection_enabled !== false
    if (!automaticTerm) {
      const validationError = manualTermValidationError(payload.term_id, payload.term_start_date)
      if (validationError) throw new Error(validationError)
    }
    const fallbackTerm = automaticTerm
      ? scheduleRequestTerm({
          automaticTermDetectionEnabled: true,
          termId: payload.term_id || '',
          termStartDate: payload.term_start_date || '',
        })
      : {
          termId: payload.term_id || DEFAULT_SETTINGS.termId,
          termStartDate: payload.term_start_date || DEFAULT_SETTINGS.termStartDate,
        }
    browserPreviewRawSchedule = browserPreviewSchedule(fallbackTerm.termId, fallbackTerm.termStartDate)
    return previewCourseEdits().schedule
  }
  if (name === 'import_schedule_to_calendar' || name === 'import_favorite_deadlines_to_calendar') {
    throw new Error('手机浏览器预览不支持导入苹果日历，请在 macOS App 中使用。')
  }
  if (name === 'fetch_weather') {
    const campusId = payload.campus_id || '01'
    const campusName = campusId === '04' ? '沙河' : '西土城'
    const district = campusId === '04' ? '昌平区' : '海淀区'
    const today = shanghaiDateString()
    const tomorrow = addDays(today, 1)
    return {
      campus_id: campusId,
      campus_name: campusName,
      district,
      current_weather: '多云',
      current_temperature: 27,
      report_time: '刚刚发布',
      source: 'https://uapis.cn',
      days: [
        { date: today, weekday: '今天', weather_day: '多云', weather_night: '雷阵雨', temp_max: 32, temp_min: 23, precipitation_probability: 40 },
        { date: tomorrow, weekday: '明天', weather_day: '晴', weather_night: '多云', temp_max: 33, temp_min: 22, precipitation_probability: 10 },
      ],
    }
  }
  if (name === 'fetch_almanac') {
    return {
      date: payload.date,
      weekday: '星期六',
      lunar_date: '七月初十',
      ganzhi_year: '丙午',
      ganzhi_month: '丙申',
      ganzhi_day: '戊辰',
      zodiac: '马',
      solar_term: null,
      lunar_festival: null,
      solar_festival: null,
      yi: '祭祀 祈福 出行',
      ji: '嫁娶 掘井',
      source: 'https://uapis.cn',
    }
  }
  if (name === 'fetch_grade_terms') {
    return { current_term_id: 'demo-term', terms: [{ id: 'demo-term', name: '示例学期 / Demo semester' }] }
  }
  if (name === 'fetch_grades') {
    return { term_id: payload?.term_id ?? 'demo-term', record_type: payload?.record_type ?? '1',
      fetched_at: contractTimestamp(), average_grade_point: '3.80', items: [
        { id: 'demo-grade-1', name: '示例课程 / Demonstration course', score: '92', credits: '3', semester_name: 'Demo semester' },
        { id: 'demo-grade-2', name: '示例实践 / Demonstration practice', score: '合格', credits: '0' },
        { id: 'demo-grade-3', name: '示例未公布 / Not published', score: '', credits: '2' },
      ] }
  }
  if (name === 'fetch_shuttle_bus') {
    const today = shanghaiDateString()
    return {
      schema_version: '1.0',
      generated_at: contractTimestamp(),
      status: 'healthy',
      source: { name: '北京邮电大学后勤部', page_url: 'https://hq.bupt.edu.cn/tzgg.htm' },
      stats: { notices: 1, images: 2, parsed_schedules: 2, needs_review: 0 },
      last_parsed_notice_id: 'preview-shuttle',
      items: [{
        id: 'preview-shuttle',
        title: '关于两校区班车运行调整的通知',
        published_at: today,
        source_url: 'https://hq.bupt.edu.cn/tzgg.htm',
        parse_status: 'parsed',
        stops: [
          { campus: '西土城路校区', location: '教三楼西侧' },
          { campus: '沙河校区', location: '学生活动中心南侧' },
        ],
        notes: ['请提前五分钟候车。'],
        schedules: [
          ['西土城路校区', '沙河校区', ['06:50', '08:30', '12:00', '16:50', '19:30']],
          ['沙河校区', '西土城路校区', ['06:30', '09:50', '13:00', '17:30', '21:10']],
        ].map(([from, to, times]) => ({
          period: { label: '当前执行时段', start_date: today, end_date: null },
          from,
          to,
          parse_status: 'parsed',
          parse_confidence: 0.98,
          parse_engine: 'browser-preview',
          rows: times.map((departureTime) => ({
            departure_time: departureTime,
            services: Object.fromEntries([
              'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday',
            ].map((weekday) => [weekday, { vehicle: '大巴', count: 1 }])),
          })),
        })),
      }],
    }
  }
  if (name === 'fetch_important_events') {
    const today = shanghaiDateString()
    return {
      fetched_at: contractTimestamp(),
      source: 'browser-preview',
      used_backup: false,
      items: [
        { id: 'preview-school-event', name: '校内创新竞赛通知示例', event_type: 'competition', source_type: 'school_notice', primary_deadline: `${addDays(today, 1)}T20:00:00+08:00`, deadline_label: '报名截止', organizer: '北京邮电大学教学云平台', official_url: 'https://ucloud.bupt.edu.cn/#/consulting?tab=1', source_name: '北京邮电大学教学云平台', source_url: 'https://ucloud.bupt.edu.cn/#/consulting?tab=1', categories: ['校内竞赛通知'], tags: [], level: null, location: null, status: 'upcoming', description: null, published_at: today, stale: false, archived: false },
        { id: 'preview-conference', name: '人工智能学术会议示例', event_type: 'conference', source_type: 'contest_ddl', primary_deadline: `${addDays(today, 3)}T19:59:59+08:00`, deadline_label: '提交截止', organizer: '示例学会', official_url: 'https://nemoyuzx.github.io/contest-ddl/', source_name: 'CCFDDL Open Deadlines', source_url: 'https://ccfddl.com/', categories: ['人工智能'], tags: ['CCF A'], level: 'CCF A', location: 'Beijing', status: 'submission_open', description: '示例会议征稿信息', published_at: null, stale: false, archived: false },
        { id: 'preview-competition-query', name: '大学生创新竞赛', event_type: 'competition', source_type: 'contest_ddl', primary_deadline: `${addDays(today, 5)}T18:00:00+08:00`, deadline_label: '报名截止', organizer: '示例组委会', official_url: 'https://nemoyuzx.github.io/contest-ddl/', source_name: 'Contest DDL', source_url: 'https://nemoyuzx.github.io/contest-ddl/', categories: ['创新创业'], tags: [], level: '国家级', location: '线上', status: 'registration_open', description: null, published_at: null, stale: false, archived: false },
      ],
    }
  }
  if (name === 'fetch_deadlines') {
    return {
      date: payload.date,
      fetched_at: contractTimestamp(),
      source: 'https://nemoyuzx.github.io/contest-ddl/data/competitions.json',
      used_backup: false,
      items: [
        { id: 'preview-competition', name: '大学生创新竞赛', event_type: 'competition', source_type: 'contest_ddl', primary_deadline: `${payload.date}T18:00:00+08:00`, organizer: '示例组委会', official_url: 'https://nemoyuzx.github.io/contest-ddl/' },
        { id: 'preview-school-notice', name: '校内学科竞赛通知示例', event_type: 'competition', source_type: 'school_notice', primary_deadline: `${payload.date}T20:00:00+08:00`, organizer: '北京邮电大学教学云平台 · 校内截止', official_url: 'https://ucloud.bupt.edu.cn/#/consulting?tab=1' },
        { id: 'preview-conference-day', name: '学术会议截稿示例', event_type: 'conference', source_type: 'contest_ddl', primary_deadline: `${payload.date}T21:00:00+08:00`, organizer: '示例学会', official_url: 'https://nemoyuzx.github.io/contest-ddl/' },
        { id: 'preview-hackathon', name: '校园黑客松', event_type: 'hackathon', source_type: 'contest_ddl', primary_deadline: `${payload.date}T23:59:59+08:00`, organizer: null, official_url: 'https://nemoyuzx.github.io/contest-ddl/' },
      ],
    }
  }
  if (name === 'fetch_deadline_calendar') {
    const today = localDateString()
    const startDate = today >= payload.start_date && today <= payload.end_date
      ? today
      : payload.start_date
    const secondDate = addDays(startDate, 1)
    const thirdDate = addDays(startDate, 2)
    const fourthDate = addDays(startDate, 3)
    return {
      start_date: startDate,
      end_date: payload.end_date,
      fetched_at: contractTimestamp(),
      source: 'https://nemoyuzx.github.io/contest-ddl/data/competitions.json',
      used_backup: false,
      items: [
        { id: 'preview-school-notice-range', name: '校内学科竞赛通知示例', event_type: 'competition', source_type: 'school_notice', primary_deadline: `${startDate}T20:00:00+08:00`, organizer: '北京邮电大学教学云平台 · 校内截止', official_url: 'https://ucloud.bupt.edu.cn/#/consulting?tab=1' },
        { id: 'preview-school-notice-range-2', name: '校内创新项目通知示例', event_type: 'competition', source_type: 'school_notice', primary_deadline: `${startDate}T21:00:00+08:00`, organizer: '北京邮电大学教学云平台 · 校内截止', official_url: 'https://ucloud.bupt.edu.cn/#/consulting?tab=1' },
        { id: 'preview-school-over-public-range', name: '校内竞赛报名提醒', event_type: 'competition', source_type: 'school_notice', primary_deadline: `${secondDate}T12:00:00+08:00`, organizer: '北京邮电大学教学云平台 · 校内截止', official_url: 'https://ucloud.bupt.edu.cn/#/consulting?tab=1' },
        { id: 'preview-competition-range', name: '大学生创新竞赛', event_type: 'competition', source_type: 'contest_ddl', primary_deadline: `${secondDate}T18:00:00+08:00`, organizer: '示例组委会', official_url: 'https://nemoyuzx.github.io/contest-ddl/' },
        { id: 'preview-conference-range', name: '人工智能会议截稿', event_type: 'conference', source_type: 'contest_ddl', primary_deadline: `${secondDate}T19:00:00+08:00`, organizer: '示例学会', official_url: 'https://nemoyuzx.github.io/contest-ddl/' },
        { id: 'preview-summer-camp-range', name: '高校夏令营', event_type: 'summer_camp', source_type: 'contest_ddl', primary_deadline: `${thirdDate}T18:00:00+08:00`, organizer: '示例高校', official_url: 'https://nemoyuzx.github.io/contest-ddl/' },
        { id: 'preview-hackathon-range', name: '校园黑客松', event_type: 'hackathon', source_type: 'contest_ddl', primary_deadline: `${fourthDate}T23:59:59+08:00`, organizer: '示例组委会', official_url: 'https://nemoyuzx.github.io/contest-ddl/' },
      ],
    }
  }
  if (name === 'fetch_custom_deadline_calendar') {
    const today = localDateString()
    const previewDate = today >= payload.start_date && today <= payload.end_date
      ? today
      : payload.start_date
    return {
      start_date: payload.start_date,
      end_date: payload.end_date,
      fetched_at: contractTimestamp(),
      source: payload.url,
      used_backup: false,
      items: [{
        id: 'custom:preview-custom-range',
        name: '自定义日程示例',
        event_type: 'custom',
        source_type: 'custom',
        primary_deadline: `${previewDate}T21:30:00+08:00`,
        organizer: '示例自定义来源',
        official_url: null,
        source_name: '示例自定义来源',
        source_url: payload.url,
      }],
    }
  }
  if (name === 'fetch_assignments') {
    return {
      date: payload.date,
      source: 'https://ucloud.bupt.edu.cn/uclass/',
      items: [],
      unavailable_reason: '浏览器预览不连接个人云课堂作业。',
    }
  }
  if (name === 'fetch_assignment_list') {
    return [{ id: 'demo-assignment', title: '示例作业 / Demonstration assignment', course_name: '示例课程', deadline: `${localDateString()} 23:59:00`, status: '未提交' }]
  }
  if (name === 'fetch_exams') {
    return { term_id: 'demo', status: 'ok', items: [{ id: 'demo-exam', name: '示例考试 / Demonstration exam', date: localDateString(), start_time: '18:00', end_time: '20:00', room: '示例教室', seat: '12' }] }
  }
  if (name === 'fetch_assignment_calendar') {
    const today = localDateString()
    const previewDate = today >= payload.start_date && today <= payload.end_date
      ? today
      : payload.start_date
    return {
      start_date: payload.start_date,
      end_date: payload.end_date,
      source: 'https://ucloud.bupt.edu.cn/uclass/',
      items: [
        { id: 'preview-assignment-range', title: '课程作业示例', course_name: '示例课程', deadline: `${previewDate}T23:59:00+08:00`, status: '未提交' },
      ],
    }
  }
  if (name === 'clear_local_data') {
    browserPreviewCourseRules = []
    browserPreviewSavedSettings = null
    return {cleared: true, restart_required: false}
  }
  if (name === 'set_interface_language') {
    return true
  }
  return null
}

function PlannerSummary({ dayCoursesCount, freeSlotsCount, matchingRoomsCount, className = '', isForecast, t }) {
  return (
    <section className={`summary-band ${className}`.trim()}>
      <div>
        <span>{t(isForecast ? '课程' : '当天课程')}</span>
        <strong>{dayCoursesCount}</strong>
      </div>
      <div>
        <span>{t('个人空闲节次')}</span>
        <strong>{freeSlotsCount}</strong>
      </div>
      <div>
        <span>{t('匹配教室')}</span>
        <strong>{matchingRoomsCount}</strong>
      </div>
    </section>
  )
}

function WeatherGlyph({ weather, size = 22 }) {
  const text = String(weather || '')
  if (/雷/.test(text)) return <CloudLightning size={size} />
  if (/雪|冰|冻/.test(text)) return <CloudSnow size={size} />
  if (/雨/.test(text)) return <CloudRain size={size} />
  if (/雾|霾|沙|尘/.test(text)) return <CloudFog size={size} />
  if (/多云|阴/.test(text)) return <Cloud size={size} />
  return <Sun size={size} />
}

function WeatherStrip({ weather, loading, error, onRetry, language, t }) {
  const [expanded, setExpanded] = useState(false)

  return (
    <section className="weather-strip" aria-label={t('校区天气')}>
      <button
        type="button"
        className="weather-strip-toggle"
        aria-expanded={expanded}
        aria-controls="weather-strip-details"
        onClick={() => setExpanded((value) => !value)}
      >
        <WeatherGlyph weather={weather?.current_weather} size={20} />
        <div className="weather-strip-heading">
          <span>{t('校区天气')}</span>
          <strong>{weather ? `${weather.campus_name} · ${weather.district}` : t('今日与明日')}</strong>
        </div>
        {weather ? <small>{weather.current_weather} {weather.current_temperature}° · {weather.report_time}</small> : null}
        <ChevronDown className="weather-strip-chevron" size={18} aria-hidden="true" />
      </button>
      <div className={`weather-strip-reveal ${expanded ? 'expanded' : ''}`} aria-hidden={!expanded} inert={!expanded}>
        <div className="weather-strip-reveal-clip">
          <div className="weather-strip-details" id="weather-strip-details">
          {loading ? (
            <div className="weather-strip-state"><Loader2 className="spin" size={18} /> {t('正在更新天气…')}</div>
          ) : error ? (
            <button type="button" className="weather-strip-state weather-retry" onClick={onRetry}>
              <AlertTriangle size={17} /> {t(error)} · {t('点击重试')}
            </button>
          ) : (
            <div className="weather-days">
              {(weather?.days || []).map((day, index) => (
                <article key={day.date}>
                  <WeatherGlyph weather={day.weather_day} />
                  <div>
                    <strong>{index === 0 ? t('今日') : t('明日')} · {formatShortDate(day.date)}</strong>
                    <span>{day.weather_day}{day.weather_night !== day.weather_day ? `${language === 'en' ? ' to ' : '转'}${day.weather_night}` : ''}</span>
                  </div>
                  <b>{day.temp_min}° / {day.temp_max}°</b>
                  {day.precipitation_probability != null ? <small>{t('降水')} {day.precipitation_probability}%</small> : null}
                </article>
              ))}
            </div>
          )}
          <a href="https://uapis.cn/docs/api-reference/get-misc-weather" target="_blank" rel="noreferrer">{t('数据：UAPI')}</a>
          </div>
        </div>
      </div>
    </section>
  )
}

function SelectedDaySchedule({ pickProps, date, weekState, slotMeta, language, t, onCourseSelect }) {
  return (
    <section className="panel selected-day-schedule">
      <div className="panel-title selected-day-title">
        <CalendarDays size={18} />
        <div>
          <h2>{formatUiCourseDate(date, language)}</h2>
          <span>{formatUiCalendarWeek(date, language)} · {formatUiTeachingWeek(weekState.weekNumber, language)} · {language === 'en' ? `${weekState.dayCourses.length} courses` : `${weekState.dayCourses.length} 门课`}</span>
        </div>
      </div>
      <div className="selected-day-course-list">
        {weekState.dayCourses.length ? weekState.dayCourses.map((course) => {
          const bounds = courseTimeBounds(course, slotMeta)
          return (
            <article key={`${date}-${course.id}`}>
              <time>{bounds.start || t('无时间')}</time>
              <div>
                <button type="button" className="course-edit-link" {...pickProps({course}, date)} onClick={() => onCourseSelect?.(course, date)}><strong><CourseName course={course} t={t} /></strong></button>
                <span>{courseTimeLabel(course, slotMeta, t('无时间'))} · {course.room || t('地点未标注')}</span>
              </div>
            </article>
          )
        }) : <div className="empty-state">{t('当天没有课程')}</div>}
      </div>
    </section>
  )
}

function AlmanacCard({ date, almanac, loading, error, onRetry, t }) {
  const festival = [almanac?.solar_term, almanac?.lunar_festival, almanac?.solar_festival]
    .filter(Boolean)
    .join(' · ')
  return (
    <section className="panel almanac-card" aria-label={`${date} ${t('黄历信息')}`}>
      <div className="panel-title">
        <CalendarRange size={18} />
        <h2>{t('黄历信息')}</h2>
      </div>
      {loading ? (
        <div className="almanac-state"><Loader2 className="spin" size={18} /> {t('正在查询…')}</div>
      ) : error ? (
        <button type="button" className="almanac-state almanac-retry" onClick={onRetry}>
          <AlertTriangle size={17} /> {t(error)} · {t('点击重试')}
        </button>
      ) : almanac ? (
        <div className="almanac-content">
          <div className="almanac-date">
            <span>{almanac.weekday}</span>
            <strong>{t('农历')} {almanac.lunar_date}</strong>
            {festival ? <small>{festival}</small> : null}
          </div>
          <div className="almanac-grid">
            <div><span>{t('岁次')}</span><strong>{almanac.ganzhi_year}年 · 肖{almanac.zodiac}</strong></div>
            <div><span>{t('月柱')}</span><strong>{almanac.ganzhi_month}月</strong></div>
            <div><span>{t('日柱')}</span><strong>{almanac.ganzhi_day}日</strong></div>
          </div>
          <div className="almanac-advice" aria-label={t('黄历宜忌')}>
            <div className="almanac-yi"><strong>{t('宜：')}</strong><span>{almanac.yi || t('暂无数据')}</span></div>
            <div className="almanac-ji"><strong>{t('忌：')}</strong><span>{almanac.ji || t('暂无数据')}</span></div>
          </div>
        </div>
      ) : null}
      <p>
        {t('民俗信息仅供参考 · 数据：')}
        <a href="https://uapis.cn/docs/api-reference/get-misc-lunartime" target="_blank" rel="noreferrer">{t('UAPI 农历')}</a>
        {' · '}
        <a href="https://api.timelessq.com/docs/api-15277838" target="_blank" rel="noreferrer">{t('Timeless 万年历')}</a>
      </p>
    </section>
  )
}

const DEADLINE_TYPE_META = {
  competition: { label: '学科竞赛', Icon: Trophy },
  conference: { label: '学术会议', Icon: CalendarDays },
  journal_special_issue: { label: '期刊专题', Icon: CalendarDays },
  summer_camp: { label: '夏令营', Icon: TentTree },
  pre_admission: { label: '预推免', Icon: TentTree },
  hackathon: { label: '黑客松', Icon: Code2 },
  custom: { label: '自定义日程', Icon: CalendarPlus },
}

function deadlineClock(value, fallback = '时间待定') {
  return deadlineMoment(value)?.clock ?? fallback
}

// Public events are grouped by the source's calendar day, so keep its wall clock too.
function publicDeadlineClock(value, fallback = '时间待定') {
  return String(value || '').match(/^\d{4}-\d{2}-\d{2}T(\d{2}:\d{2})/)?.[1] || fallback
}

function deadlineItemEnabled(item, enabledTypes) {
  if (item.source_type === 'custom') return Boolean(enabledTypes.custom)
  return item.source_type === 'school_notice'
    ? Boolean(enabledTypes.school_notice)
    : Boolean(enabledTypes[item.event_type])
}

function supplementalEntryPrefix(entry, t) {
  if (entry.type === 'exam') return t('考试')
  if (entry.type === 'assignment') return t('作')
  if (entry.type === 'school-notice') return t('赛')
  return 'DDL'
}

function supplementalEntryKind(entry, language, t) {
  if (entry.type === 'exam') return t('考试')
  if (entry.type === 'assignment') return language === 'en' ? 'Assignment' : '作业'
  if (entry.type === 'school-notice') return t('校内竞赛通知')
  return t(DEADLINE_TYPE_META[entry.deadlineType]?.label || '其它 DDL')
}

function agendaViewLabel(view, t) {
  if (view === 'month') return t('月视图全天日程')
  if (view === 'week') return t('周视图全天日程')
  return t('日视图全天日程')
}

function datesInRange(startDate, endDate) {
  const dates = []
  let current = startDate
  while (current <= endDate && dates.length < 370) {
    dates.push(current)
    current = addDays(current, 1)
  }
  return dates
}

function datePart(value) {
  return String(value || '').slice(0, 10)
}

function formatUiCalendarTitle(dateString, view, language) {
  if (language === 'zh-Hans') return formatCalendarTitle(dateString, view)
  const date = dateFromString(dateString)
  if (view === 'year') return String(date.getFullYear())
  return new Intl.DateTimeFormat(uiDateLocale(language), {
    calendar: 'gregory',
    year: 'numeric',
    month: view === 'day' ? 'short' : 'long',
    ...(view === 'day' ? { day: 'numeric' } : {}),
  }).format(date)
}

const courseDateFormatters = new Map()

function formatUiCourseDate(dateString, language) {
  if (language === 'zh-Hans') return formatCourseDate(dateString)
  const locale = uiDateLocale(language)
  let formatter = courseDateFormatters.get(locale)
  if (!formatter) {
    formatter = new Intl.DateTimeFormat(locale, {
      calendar: 'gregory', timeZone: 'UTC', year: 'numeric', month: 'long', day: 'numeric', weekday: 'long',
    })
    courseDateFormatters.set(locale, formatter)
  }
  const date = dateFromString(dateString)
  return formatter.format(Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()))
}

function formatUiTeachingWeek(weekNumber, language) {
  return localizedWeek('teaching', weekNumber, language)
}

function formatUiCalendarWeek(dateString, language) {
  const weekNumber = calendarWeekOfYear(dateString)
  return localizedWeek('calendar', weekNumber, language)
}

function AssignmentDeadlineCard({ pickProps, date, response, loading, error, onRetry, t }) {
  return (
    <section className="panel assignment-deadline-card" aria-label={`${date} ${t('云课堂作业截止')}`}>
      <div className="panel-title">
        <ClipboardList size={18} />
        <h2>{t('课程作业 DDL')}</h2>
      </div>
      {loading ? (
        <div className="deadline-state"><Loader2 className="spin" size={18} /> {t('正在同步云课堂作业…')}</div>
      ) : error ? (
        <button type="button" className="deadline-state deadline-retry" onClick={onRetry}>
          <AlertTriangle size={17} /> {t(error)} · {t('点击重试')}
        </button>
      ) : response?.items?.length ? (
        <div className="deadline-list">
          {response.items.map((item) => (
            <article key={courseActivityKey(item)} className="assignment" {...pickProps({assignmentItem:item}, date, true)}>
              <div>
                <strong>{item.title}</strong>
                <span>{item.course_name || t('课程名称未标注')}{item.status ? ` · ${item.status}` : ''}</span>
              </div>
              <time>{deadlineClock(item.deadline, t('时间待定'))}</time>
            </article>
          ))}
        </div>
      ) : (
        <div className="deadline-empty">{response?.unavailable_reason || t('当天没有课程作业截止')}</div>
      )}
      <p>{t('第三方来源')}：{t('北京邮电大学云邮教学空间')}</p>
      <a className="external-action-button" href="https://ucloud.bupt.edu.cn/uclass/" target="_blank" rel="noreferrer"><ExternalLink size={15} aria-hidden="true" />{t('打开教学云平台')}</a>
    </section>
  )
}

function ContestDeadlineCard({
  pickProps, date,
  response,
  loading,
  error,
  items: suppliedItems,
  enabledTypes,
  isFavorite,
  onToggleFavorite,
  onRetry,
  t,
}) {
  const items = suppliedItems
    || (response?.items || []).filter((item) => deadlineItemEnabled(item, enabledTypes))
  const showsContestSource = items.some((item) => item.source_type === 'contest_ddl')
    || Object.entries(enabledTypes).some(([type, enabled]) => (
      enabled && type !== 'school_notice' && type !== 'custom'
    ))
  const showsSchoolSource = items.some((item) => item.source_type === 'school_notice')
    || Boolean(enabledTypes.school_notice)
  const customSources = [...new Map(items
    .filter((item) => item.source_type === 'custom')
    .map((item) => {
      const name = item.source_name || t('自定义日程')
      const rawURL = String(item.source_url || '')
      const url = rawURL.startsWith('https://') && !rawURL.includes('@') ? rawURL : ''
      return [`${name}\u001f${url}`, { name, url }]
    })).values()]
  return (
    <section className="panel contest-deadline-card" aria-label={`${date} ${t('竞赛与活动截止')}`}>
      <div className="panel-title">
        <Trophy size={18} />
        <h2>{t('竞赛与活动 DDL')}</h2>
      </div>
      {loading && !items.length ? (
        <div className="deadline-state"><Loader2 className="spin" size={18} /> {t('正在更新实时 DDL…')}</div>
      ) : error && !items.length ? (
        <button type="button" className="deadline-state deadline-retry" onClick={onRetry}>
          <AlertTriangle size={17} /> {t(error)} · {t('点击重试')}
        </button>
      ) : items.length ? (
        <div className="deadline-list">
          {items.map((item) => {
            const meta = item.source_type === 'school_notice'
              ? { label: t('校内竞赛通知'), Icon: Trophy }
              : DEADLINE_TYPE_META[item.event_type] || DEADLINE_TYPE_META.competition
            const ItemIcon = meta.Icon
            const visualKind = calendarDeadlineVisualKind(item)
            const body = (
              <>
                <ItemIcon size={17} />
                <div>
                  <strong>{item.name}</strong>
                  <span>{t(meta.label)}{item.organizer ? ` · ${item.organizer}` : ''}</span>
                </div>
                <time>{publicDeadlineClock(item.primary_deadline, t('时间待定'))}</time>
              </>
            )
            return (
              <article key={favoriteDeadlineKey(item)} className={`deadline-favorite-row ${visualKind}`}>
                {item.official_url ? (
                  <a {...pickProps({deadlineItem:item}, date, false)} className="deadline-event-main" href={item.official_url} target="_blank" rel="noreferrer">{body}</a>
                ) : <div {...pickProps({deadlineItem:item}, date, true)} className="deadline-event-main">{body}</div>}
                <button
                  type="button"
                  className={`deadline-favorite-button ${isFavorite(item) ? 'active' : ''}`}
                  aria-label={isFavorite(item) ? t('取消收藏') : t('收藏')}
                  aria-pressed={isFavorite(item)}
                  onClick={() => onToggleFavorite(item)}
                >
                  <Star size={18} fill={isFavorite(item) ? 'currentColor' : 'none'} />
                </button>
              </article>
            )
          })}
        </div>
      ) : (
        <div className="deadline-empty">{t('当天没有已启用类型的报名或提交截止')}</div>
      )}
      {showsContestSource || showsSchoolSource ? (
        <p>
          {showsSchoolSource
            ? `${t('校内竞赛通知由脚本从学校内部网站公开通知页提取整理，仅供参考。')} `
            : ''}
          {t('第三方来源')}：
          {showsContestSource ? (
            <>
              <a href="https://nemoyuzx.github.io/contest-ddl/" target="_blank" rel="noreferrer">Contest DDL</a>
              {' · '}{t('备用：')}
              <a href="https://where-to-study.cn/contest-ddl/" target="_blank" rel="noreferrer">Contest DDL mirror</a>
              {' · '}
              <a href="https://where-to-study.cn/api/contest-events" target="_blank" rel="noreferrer">contest-events API</a>
            </>
          ) : null}
          {showsContestSource && showsSchoolSource ? ' · ' : null}
          {showsSchoolSource ? (
            <>
              {t('校内：')}
              <a href="https://where-to-study.cn/api/contest-notices" target="_blank" rel="noreferrer">{t('竞赛通知 API')}</a>
            </>
          ) : null}
          {response?.used_backup && showsContestSource ? t('（本次已使用备用源）') : ''}
        </p>
      ) : null}
      {customSources.map((source) => (
        <p key={`${source.name}-${source.url}`}>
          {t('自定义日程来源：')}
          {source.url ? (
            <a href={source.url} target="_blank" rel="noreferrer">{source.name}</a>
          ) : source.name}
        </p>
      ))}
    </section>
  )
}

function FavoriteDeadlineManager({ items, onRemove, t }) {
  return (
    <section className="favorite-manager-page" aria-label={t('收藏管理')}>
      {items.length ? (
        <div className="favorite-manager-list">
          {items.map((item) => {
            const meta = item.source_type === 'school_notice'
              ? { label: t('校内竞赛通知'), Icon: Trophy }
              : DEADLINE_TYPE_META[item.event_type] || DEADLINE_TYPE_META.custom
            const ItemIcon = meta.Icon
            const details = (
              <>
                <ItemIcon size={18} />
                <div>
                  <strong>{item.name}</strong>
                  <span>{datePart(item.primary_deadline)} {publicDeadlineClock(item.primary_deadline)} · {t(meta.label)}</span>
                  {item.organizer ? <small>{item.organizer}</small> : null}
                </div>
              </>
            )
            return (
              <article key={favoriteDeadlineKey(item)}>
                {item.official_url ? (
                  <a href={item.official_url} target="_blank" rel="noreferrer">{details}</a>
                ) : <div className="favorite-manager-item-main">{details}</div>}
                <button
                  type="button"
                  className="deadline-favorite-button active"
                  aria-label={t('取消收藏')}
                  onClick={() => onRemove(item)}
                ><Star size={19} fill="currentColor" /></button>
              </article>
            )
          })}
        </div>
      ) : (
        <div className="favorite-manager-empty">
          <Star size={36} />
          <strong>{t('暂无收藏日程')}</strong>
          <p>{t('收藏会保存完整日程；来源关闭、请求失败或上游删除后仍会显示。')}</p>
        </div>
      )}
    </section>
  )
}

function CourseName({ course, t }) {
  return <span className="course-name-with-badge">{course.event_kind === 'exam' ? <span className="course-exam-badge">{t('考试')}</span> : null}<span>{course.name || t('课程名称未标注')}</span></span>
}

async function command(name, payload) {
  if (isBrowserPreview()) return browserPreviewCommand(name, payload)
  if (!hasTauriRuntime()) {
    throw new Error('应用后端未连接，请从安装后的桌面应用启动。')
  }

  try {
    if (payload === undefined) return await invoke(name)
    return await invoke(name, { payload })
  } catch (error) {
    const commandError = new Error(normalizeError(error))
    commandError.accountScopeCleared = Boolean(error?.account_scope_cleared)
    throw commandError
  }
}

function CourseManagementDialog({ title, busy, onClose, children, t, closeLabel }) {
  const titleId=useId()
  const dialogRef = useRef(null)
  const closeRef = useRef(null)
  const controlsRef = useRef({ busy, onClose })
  controlsRef.current = { busy, onClose }
  useEffect(() => {
    if (!busy && !dialogRef.current?.contains(document.activeElement)) closeRef.current?.focus()
  }, [busy])
  useEffect(() => {
    const previouslyFocused = document.activeElement
    closeRef.current?.focus()
    const handleKey = (event) => {
      if (event.key === 'Escape') {
        event.preventDefault()
        event.stopImmediatePropagation()
        if (!controlsRef.current.busy) controlsRef.current.onClose()
      } else if (event.key === 'Tab') {
        const items = dialogRef.current?.querySelectorAll('button:not(:disabled), input:not(:disabled), textarea:not(:disabled), [href]')
        if (!items?.length) return
        const first = items[0]
        const last = items[items.length - 1]
        if (!dialogRef.current.contains(document.activeElement)) {
          event.preventDefault()
          first.focus()
        } else if (event.shiftKey && document.activeElement === first) {
          event.preventDefault()
          last.focus()
        } else if (!event.shiftKey && document.activeElement === last) {
          event.preventDefault()
          first.focus()
        }
      }
    }
    window.addEventListener('keydown', handleKey, true)
    return () => {
      window.removeEventListener('keydown', handleKey, true)
      if (previouslyFocused instanceof HTMLElement && previouslyFocused.isConnected) previouslyFocused.focus()
    }
  }, [])
  return (
    <div className="calendar-agenda-backdrop course-management-backdrop" onMouseDown={(event) => {
      if (event.target === event.currentTarget && !busy) onClose()
    }}>
      <section ref={dialogRef} className="calendar-agenda-dialog course-management-dialog" role="dialog" aria-modal="true" aria-labelledby={titleId} aria-busy={busy}>
        <header>
          <h2 id={titleId}>{title}</h2>
          <button ref={closeRef} type="button" onClick={onClose} disabled={busy} aria-label={closeLabel || t('关闭课程详情')}><X size={19} /></button>
        </header>
        <div className="course-management-body">{children}</div>
      </section>
    </div>
  )
}

function CourseEditDialog({ selection, busy, error, onClose, onDelete, t, language, slotMeta }) {
  const [scope, setScope] = useState('once')
  const bounds = courseTimeBounds(selection.course, slotMeta)
  if (selection.course.event_kind === 'exam') return (
    <CourseManagementDialog title={t('考试详情')} busy={false} onClose={onClose} t={t}>
      <div className="course-edit-summary">
        <h3><CourseName course={selection.course} t={t} /></h3>
        <p>{formatUiCourseDate(selection.date, language)} · {courseTimeLabel(selection.course, slotMeta, t('无时间'))}</p>
        <p>{selection.course.room || t('地点未标注')}</p>
        <p>{selection.course.section_text}</p>
        {!bounds.timed && examTimeNote(selection.course.time_range, selection.date) ? <p>{examTimeNote(selection.course.time_range, selection.date)}</p> : null}
        <p>{t('考试安排来自学校教务服务，不支持本地删除。')}</p>
      </div>
    </CourseManagementDialog>
  )
  return (
    <CourseManagementDialog title={t('课程详情')} busy={busy} onClose={onClose} t={t}>
      <div className="course-edit-summary">
        <h3>{selection.course.name}</h3>
        <p>{formatUiCourseDate(selection.date, language)} · {bounds.start}-{bounds.end}</p>
        <p>{selection.course.teacher || t('教师未标注')} · {selection.course.room || t('地点未标注')}</p>
        <p>{selection.termId}</p>
      </div>
      <CoursePeriodDetails course={selection.course} slots={slotMeta} language={language} />
      <fieldset className="course-delete-options" disabled={busy}>
        <legend>{t('选择删除范围')}</legend>
        {[
          ['once', '仅删除本次', '只移除所选日期、节次的这一次课程。'],
          ['whole', '删除本学期整门课程', '移除这门课程本学期所有日期与节次。'],
        ].map(([value, label, hint]) => (
          <label key={value} className={scope === value ? 'selected' : ''}>
            <input type="radio" name="course-delete-scope" value={value} checked={scope === value} onChange={() => setScope(value)} />
            <span><strong>{t(label)}</strong><small>{t(hint)}</small></span>
          </label>
        ))}
      </fieldset>
      <p className="course-edit-note">{t('只修改本机个人课表，可在设置中恢复；不修改学校数据、作业 DDL 或已经导出的系统日历。')}</p>
      {error ? <p className="course-edit-error" role="alert">{t(error)}</p> : null}
      <div className="course-edit-actions">
        <button type="button" className="secondary" onClick={onClose} disabled={busy}>{t('取消')}</button>
        <button type="button" className="danger" onClick={() => onDelete(scope)} disabled={busy}>
          {busy ? <Loader2 className="spin" size={17} /> : <Trash2 size={17} />}
          {t(scope === 'whole' ? '确认删除整门课程' : '确认删除本次')}
        </button>
      </div>
    </CourseManagementDialog>
  )
}

function App() {
  const [reminderSettingsStatus, setReminderSettingsStatus] = useState('')
  const colorTheme = useColorTheme()
  const calendarThemePalette = useMemo(() => colorTheme.theme.preset === 'default'
    ? null : resolvedColorTheme(colorTheme.theme, colorTheme.dark), [colorTheme.theme, colorTheme.dark])
  const [activePage, setActivePage] = useState('planner')
  const [metadata, setMetadata] = useState({
    campuses: [],
    slots: FALLBACK_SLOTS,
    supports_calendar_import: false,
  })
  const [settings, setSettings] = useState(() => ({ ...DEFAULT_SETTINGS }))
  const courseDataOwner=useRef(null)
  if(!courseDataOwner.current)courseDataOwner.current=new CourseDataOwner(command,{nativeNotices:hasTauriRuntime()})
  const sharedCourseData=useCourseData(courseDataOwner.current)
  const {newAssignments=[],newAssignmentCount=0}=sharedCourseData
  const appShellRef = useRef(null)
  const languageReadinessRef = useRef({target:null,ready:false})
  const uiLanguage = resolvedUiLanguage(settings.uiLanguage, navigator.languages || [navigator.language])
  const languageTransition = useLanguageTransition({rootRef:appShellRef,
    apply:value=>updateSettingImmediately('uiLanguage',value),currentLanguage:uiLanguage,activePage,
    ready:target=>languageReadinessRef.current.target===target && languageReadinessRef.current.ready,
    resolve:value=>resolvedUiLanguage(value,navigator.languages || [navigator.language])})
  const t = useMemo(() => translator(uiLanguage), [uiLanguage])
  const uiWeekdayLabels = useMemo(() => Array.from({length:7}, (_, index) =>
    new Intl.DateTimeFormat(uiDateLocale(uiLanguage), {weekday:'short', timeZone:'UTC'})
      .format(new Date(Date.UTC(2026, 0, 5 + index)))), [uiLanguage])
  const [queryCampusId, setQueryCampusId] = useState(DEFAULT_SETTINGS.campusId)
  const [calendarDate, setCalendarDate] = useState(localDateString())
  const [calendarView, setCalendarView] = useState('week')
  const [calendarMotion, setCalendarMotion] = useState('')
  const [monthExpanded, setMonthExpanded] = useState(true)
  const [desktopMonthEventRows, setDesktopMonthEventRows] = useState(4)
  const [calendarAgendaDialog, setCalendarAgendaDialog] = useState(null)
  const [calendarAssignmentDetail, setCalendarAssignmentDetail] = useState(null)
  const [calendarDeadlineGroup, setCalendarDeadlineGroup] = useState(null)
  const [compactCalendarLayout, setCompactCalendarLayout] = useState(
    () => window.matchMedia('(max-width: 720px)').matches,
  )
  const [narrowTimeline, setNarrowTimeline] = useState(
    () => window.matchMedia('(max-width: 1100px)').matches,
  )
  const [schedule, setSchedule] = useState(null)
  const [courseDeletions, setCourseDeletions] = useState([])
  const [sharingOpen,setSharingOpen] = useState(false)
  const picking = useCalendarSelection({schedule, account:settings.account, termStart:settings.termStartDate,
    active:activePage === 'calendar', date:calendarDate, view:calendarView,
    cloudRevision:courseDataOwner.current.cloudRevision, qmRevision:courseDataOwner.current.qmRevision})
  useEffect(() => {
    if (!picking.enabled && sharingOpen && sharingOpen !== true) setSharingOpen(false)
  }, [picking.enabled, sharingOpen])
  const [activityLibrary, setActivityLibrary] = useState(readActivities)
  const [activityEditor, setActivityEditor] = useState(null)
  const [savedActivity, setSavedActivity] = useState(null)
  const activityFocus = useRef(null)
  const activitiesByDate = useMemo(() => indexActivities(activityLibrary.records), [activityLibrary])
  const activitiesFor = date => activitiesByDate.get(date) || []
  const activityEntriesFor = date => activitiesFor(date).map(activity => activityEntry(activity, t))
  function openActivity(original = null) {
    setCalendarAgendaDialog(null)
    setCalendarPopover(null)
    setSavedActivity(null)
    activityFocus.current = null
    setActivityEditor({ date: original?.date || calendarDate, original })
  }
  async function storeActivity(original, draft) {
    const { records, saved } = await changeActivity(original, draft)
    setActivityLibrary({ records })
    setActivityEditor(null)
    // Keep the displayed date until the user chooses to navigate. Changing
    // calendarDate would also start the ordinary almanac and holiday queries.
    if (saved && (saved.date !== calendarDate || calendarView === 'year')) setSavedActivity(saved)
    else activityFocus.current = saved?.id
  }
  useEffect(() => {
    if (activePage !== 'calendar' || activityEditor || calendarMotion) return
    const id = activityFocus.current
    if (!id) return
    const node = calendarAnimatedSurfaceRef.current?.querySelector('[data-activity-id="' + id + '"]')
    activityFocus.current = null
    if (!node) return
    node.scrollIntoView({block: 'nearest', inline: 'nearest', behavior: 'instant'})
  }, [activityEditor, activityLibrary, activePage, calendarDate, calendarView, calendarMotion])
  useEffect(() => {
    if (!savedActivity) return
    const handle = window.setTimeout(() => setSavedActivity(null), 8000)
    return () => window.clearTimeout(handle)
  }, [savedActivity])
  const [sharedLibrary,setSharedLibrary] = useState(readShared)
  const [sharedDetail,setSharedDetail] = useState(null)
  useEffect(() => {
    function syncShared(event) {
      if (event.key === null || event.key === ACTIVITY_STORAGE_KEY) {
        setActivityLibrary(readActivities())
        setSavedActivity(null)
        // An unrelated change in another window must not throw away this draft.
        if (event.newValue == null) setActivityEditor(null)
        setCalendarAgendaDialog(null)
        picking.clear()
      }
      if (event.key !== null && event.key !== SHARED_STORAGE_KEY) return
      const library = readShared()
      setSharedLibrary(library)
      setSharedDetail(detail => library.records.some(row => row.enabled && row.id === detail?.course.sharedId) ? detail : null)
    }
    window.addEventListener('storage', syncShared)
    return () => window.removeEventListener('storage', syncShared)
  }, [])
  async function storeShared(change) {
    const revision = localDataClearRevision.current
    try {
      await updateShared(records => {
        if (revision !== localDataClearRevision.current) throw new Error('changed')
        return change(records)
      })
    } finally {
      if (revision === localDataClearRevision.current) setSharedLibrary(readShared())
    }
  }
  const [courseEditDialog, setCourseEditDialog] = useState(null)
  const [courseRecoveryOpen, setCourseRecoveryOpen] = useState(false)
  const [courseEditBusy, setCourseEditBusy] = useState(false)
  const [courseEditError, setCourseEditError] = useState('')
  const courseEditRevisionRef = useRef(0)
  const courseEditBusyRef = useRef(false)
  const [todaySlots, setTodaySlots] = useState([])
  const [skipPast, setSkipPast] = useState(false)
  const [roomDateChoice, setRoomDateChoice] = useState('')
  const [forecastSlots, setForecastSlots] = useState(null)
  const [todayBuildings, setTodayBuildings] = useState([])
  const [forecastBuildings, setForecastBuildings] = useState([])
  const [minSeats, setMinSeats] = useState(0)
  const [todayPersonalSchedule, setTodayPersonalSchedule] = useState(true)
  const [forecastPersonalSchedule, setForecastPersonalSchedule] = useState(true)
  const [calendarPopover, setCalendarPopover] = useState(null)
  const [holidayDataByYear, setHolidayDataByYear] = useState(bundledHolidayYears)
  const [holidayLoader] = useState(() => createHolidayLoader(
    year => command('fetch_holidays', {year}),
    (year, response) => setHolidayDataByYear(current => {
      if (!response && current[year]?.items?.length) return current
      return {...current, [year]: response ?? {year, items: []}}
    }),
  ))
  const [now, setNow] = useState(() => new Date())
  const [loadingTasks, setLoadingTasks] = useState([])
  const [error, setError] = useState('')
  const [settingsSaved, setSettingsSaved] = useState(false)
  const [settingsSaving, setSettingsSaving] = useState(false)
  const [settingsLoaded, setSettingsLoaded] = useState(false)
  const desktopUpdatesSupported = hasTauriRuntime() && Boolean(metadata.desktop_update_platform)
  const desktopAutomaticUpdates = desktopUpdatesSupported && metadata.desktop_automatic_updates === true
  const [desktopUpdates] = useState(() => new DesktopUpdateCheck(payload => command('check_desktop_update', payload), {
    getItem: key => window.localStorage.getItem(key),
    setItem: (key, value) => window.localStorage.setItem(key, value),
    removeItem: key => window.localStorage.removeItem(key),
  }))
  const desktopUpdate = useSyncExternalStore(desktopUpdates.subscribe, desktopUpdates.getSnapshot)
  const desktopUpdateSettingsRef = useRef(null)
  const desktopUpdateSettingsRequested = useRef(false)
  const [desktopReleaseLinkError, setDesktopReleaseLinkError] = useState(null)
  const [qmplusFeatureSaving, setQMplusFeatureSaving] = useState(false)
  const [calendarImportedPath, setCalendarImportedPath] = useState('')
  const [clearConfirmationOpen, setClearConfirmationOpen] = useState(false)
  const [privacyPolicyOpen, setPrivacyPolicyOpen] = useState(false)
  const [favoriteManagerOpen, setFavoriteManagerOpen] = useState(false)
  const [favoriteDeadlines, setFavoriteDeadlines] = useState(loadFavoriteDeadlines)
  const [weather, setWeather] = useState(null)
  const [weatherLoading, setWeatherLoading] = useState(false)
  const [weatherError, setWeatherError] = useState('')
  const [almanacByDate, setAlmanacByDate] = useState({})
  const [almanacLoadingDate, setAlmanacLoadingDate] = useState('')
  const [almanacErrorByDate, setAlmanacErrorByDate] = useState({})
  const [deadlinesByDate, setDeadlinesByDate] = useState({})
  const [deadlinesLoadingDate, setDeadlinesLoadingDate] = useState('')
  const [deadlinesErrorByDate, setDeadlinesErrorByDate] = useState({})
  const [customDeadlinesByDate, setCustomDeadlinesByDate] = useState({})
  const [customDeadlinesLoadingDate, setCustomDeadlinesLoadingDate] = useState('')
  const [customDeadlinesErrorByDate, setCustomDeadlinesErrorByDate] = useState({})
  const [assignmentsByDate, setAssignmentsByDate] = useState({})
  const [assignmentsLoadingDate, setAssignmentsLoadingDate] = useState('')
  const [assignmentsErrorByDate, setAssignmentsErrorByDate] = useState({})
  const [calendarSupplementRevision, setCalendarSupplementRevision] = useState(0)
  const autoFetchedScheduleKey = useRef('')
  const calendarPopoverRef = useRef(null)
  const calendarGestureRef = useRef(null)
  const calendarTransitionHostRef = useRef(null)
  const calendarAnimatedSurfaceRef = useRef(null)
  const calendarOutgoingSurfaceRef = useRef(null)
  const calendarMotionTimerRef = useRef(null)
  const calendarMotionEpochRef = useRef(0)
  const calendarPendingTransitionRef = useRef(null)
  const monthExpansionTimerRef = useRef(null)
  const monthExpansionFrameRef = useRef(0)
  const monthExpansionEpochRef = useRef(0)
  const suppressCalendarClickUntilRef = useRef(0)
  const pageContentRef = useRef(null)
  const savedCredentialState = useRef({ account: '', hasSavedPassword: false })
  const credentialStateRevision = useRef(0)
  const localDataClearRevision = useRef(0)
  const clearingDataRef = useRef(false)
  const qmplusFeatureRevision = useRef(0)
  const qmplusFeatureWork = useRef(null)
  const privacyTriggerRef = useRef(null)
  const yearClickTimerRef = useRef(null)
  const clearCancelButtonRef = useRef(null)
  const weatherRevisionRef = useRef(0)
  const weatherRequestRef = useRef(null)
  const almanacRevisionRef = useRef(0)
  const deadlinesRevisionRef = useRef(0)
  const assignmentsRevisionRef = useRef(0)
  const assignmentCredentialRevisionRef = useRef(0)
  const requestedCalendarSupplementRanges = useRef(new Set())
  const deadlineCoveredDatesRef = useRef(new Set())
  const deadlinePreheatPromiseRef = useRef(null)
  const deadlinePreheatTimerRef = useRef(null)
  const deadlinePreheatEnabledRef = useRef(false)
  const calendarDateRef = useRef(calendarDate)
  const calendarViewRef = useRef(calendarView)
  const activePageRef = useRef(activePage)
  const almanacByDateRef = useRef(almanacByDate)
  const todayDate = shanghaiDateString(now)
  const calendarHolidayItems = useMemo(
    () => Object.values(holidayDataByYear).flatMap((data) => data.items || []),
    [holidayDataByYear],
  )
  const queryCampus = metadata.campuses?.find(campus => campus.id === queryCampusId)?.name
  const forecast = useRoomForecast(command, {
    campus: activePage === 'planner' ? queryCampus : null, choice: roomDateChoice,
    today: todayDate, calendarHolidays: calendarHolidayItems, revision: localDataClearRevision.current,
  })
  const {days:roomDays, date:roomDate} = forecast
  const isForecast = roomDate !== todayDate
  const selectedBuildings = isForecast ? forecastBuildings : todayBuildings
  const setSelectedBuildings = isForecast ? setForecastBuildings : setTodayBuildings
  const canUsePersonalSchedule = Boolean(schedule && (!hasTauriRuntime() || settings.hasSavedPassword))
  const usePersonalSchedule = canUsePersonalSchedule && (isForecast ? forecastPersonalSchedule : todayPersonalSchedule)
  const setUsePersonalSchedule = isForecast ? setForecastPersonalSchedule : setTodayPersonalSchedule
  function clearBuildingSelections() {
    setTodayBuildings([])
    setForecastBuildings([])
  }
  const todayAvailability = useTodayClassrooms(command, {
    campusId: queryCampusId,
    today: todayDate,
    enabled: settingsLoaded && !settingsSaving && !loadingTasks.includes('clear-local-data'),
    active: activePage === 'planner' && !isForecast,
    preview: !hasTauriRuntime(),
    listen: hasTauriRuntime() ? listen : null,
  })
  const classrooms = todayAvailability.classrooms
  useEffect(() => {
    if (roomDateChoice && !isForecast) setRoomDateChoice('')
  }, [roomDateChoice, isForecast])
  const todayYear = todayDate.slice(0, 4)
  const builtInDeadlineSourcesActive = builtInDeadlineSourcesEnabled(settings)
  const loading = loadingTasks[loadingTasks.length - 1] || ''
  calendarDateRef.current = calendarDate
  calendarViewRef.current = calendarView
  activePageRef.current = activePage
  almanacByDateRef.current = almanacByDate

  useEffect(() => {
    if (desktopUpdatesSupported) desktopUpdates.setInstalledVersion(metadata.app_version)
  }, [desktopUpdates, desktopUpdatesSupported, metadata.app_version])

  useEffect(() => {
    if (!desktopAutomaticUpdates || !settingsLoaded) return undefined
    const updateForeground = () => {
      const foreground = desktopUpdateIsForeground()
      desktopUpdates.setForeground(foreground)
      if (foreground) void desktopUpdates.check({ automatic: true })
    }
    const leaveForeground = () => desktopUpdates.setForeground(false)
    updateForeground()
    window.addEventListener('focus', updateForeground)
    window.addEventListener('blur', leaveForeground)
    document.addEventListener('visibilitychange', updateForeground)
    return () => {
      window.removeEventListener('focus', updateForeground)
      window.removeEventListener('blur', leaveForeground)
      document.removeEventListener('visibilitychange', updateForeground)
    }
  }, [desktopUpdates, desktopAutomaticUpdates, settingsLoaded])

  useEffect(() => {
    const version = desktopUpdate.notice?.version
    if (!version || savedActivity) return undefined
    let confirmationFrame
    // Let the banner render before acknowledging it. Visibility can change
    // between receiving the response and the first paint.
    const renderFrame = window.requestAnimationFrame(() => {
      confirmationFrame = window.requestAnimationFrame(() => {
        if (desktopUpdateIsForeground()) desktopUpdates.markNoticeDisplayed(version)
      })
    })
    return () => {
      window.cancelAnimationFrame(renderFrame)
      if (confirmationFrame !== undefined) window.cancelAnimationFrame(confirmationFrame)
    }
  }, [desktopUpdates, desktopUpdate.notice, savedActivity])

  useEffect(() => {
    try {
      window.localStorage.setItem(
        FAVORITE_DEADLINES_STORAGE_KEY,
        JSON.stringify(normalizeFavoriteDeadlines(favoriteDeadlines)),
      )
    } catch {
      // Public event favorites remain usable for this session if the WebView
      // storage quota is unavailable; no source/network action is retried here.
    }
  }, [favoriteDeadlines])

  useEffect(() => {
    const handleDesktopShortcut = (event) => {
      if (activityEditor || courseEditDialog || courseRecoveryOpen || sharingOpen || sharedDetail || picking.picker) return
      const target = event.target instanceof Element ? event.target : null
      if (target?.closest('input, textarea, select, [contenteditable="true"]')) return
      if (event.altKey && !event.ctrlKey && !event.metaKey) {
        const destination = { '1': 'planner', '2': 'calendar', '3': 'courses', '4': 'query', '5': 'settings' }[event.key]
        if (destination) {
          event.preventDefault()
          setActivePage(destination)
          setFavoriteManagerOpen(false)
          return
        }
      }
      if (event.key === 'Escape') {
        if (!calendarPopover && !calendarAgendaDialog && !calendarDeadlineGroup && !calendarAssignmentDetail) picking.clear()
        setCalendarPopover(null)
        setCalendarAgendaDialog(null)
        setFavoriteManagerOpen(false)
        return
      }
      if (activePage !== 'calendar' || event.ctrlKey || event.metaKey) return
      const view = { d: 'day', w: 'week', m: 'month', y: 'year' }[event.key.toLowerCase()]
      if (view && !event.altKey) {
        event.preventDefault()
        chooseCalendarView(view)
        return
      }
      if (event.key === 'PageUp' || (event.altKey && event.key === 'ArrowLeft')) {
        event.preventDefault()
        moveCalendar(-1)
      } else if (event.key === 'PageDown' || (event.altKey && event.key === 'ArrowRight')) {
        event.preventDefault()
        moveCalendar(1)
      } else if (event.key === 'Home' && !event.altKey) {
        event.preventDefault()
        transitionCalendar(todayDate, calendarView)
      }
    }
    window.addEventListener('keydown', handleDesktopShortcut)
    return () => window.removeEventListener('keydown', handleDesktopShortcut)
  }, [activePage, calendarDate, calendarView, todayDate, activityEditor, courseEditDialog, courseRecoveryOpen, sharingOpen, sharedDetail, picking.picker, calendarPopover, calendarAgendaDialog, calendarDeadlineGroup, calendarAssignmentDetail])

  const calendarMonthKey = calendarDate.slice(0, 7)
  const calendarScrollSurfaceKey = calendarSurfaceKey(calendarView, calendarDate)

  useEffect(() => {
    const clearing=loading==='clear-local-data'
    courseDataOwner.current.configure({
      cloudKey:`${localDataClearRevision.current}:${assignmentCredentialRevisionRef.current}`,
      cloudEnabled:settingsLoaded&&!clearing&&(!hasTauriRuntime()||settings.hasSavedPassword),
      qmKey:localDataClearRevision.current,qmEnabled:settingsLoaded&&!clearing&&settings.qmplusEnabled,
      term:schedule?.term_id||settings.termId,
    })
  },[settingsLoaded,settings.hasSavedPassword,settings.qmplusEnabled,settings.termId,schedule?.term_id,calendarSupplementRevision,loading])

  useEffect(()=>{
    let release,live=true
    if(hasTauriRuntime())listen('qmplus:changed',()=>{void courseDataOwner.current.reloadQM(true).catch(()=>{})})
      .then(value=>{if(live)release=value;else value()}).catch(()=>{})
    return()=>{live=false;release?.();courseDataOwner.current.dispose()}
  },[])

  useEffect(()=>{
    let previous=courseDataOwner.current.getSnapshot().assignments
    return courseDataOwner.current.subscribe(()=>{
      const value=courseDataOwner.current.getSnapshot()
      if(value.assignments===previous)return
      previous=value.assignments
      if(value.assignments===null){setAssignmentsByDate({});return}
      setAssignmentsByDate(current=>Object.fromEntries(Object.keys(current).map(date=>[date,{
        date,source:'https://ucloud.bupt.edu.cn/uclass/',unavailable_reason:null,
        items:value.assignments.filter(item=>assignmentDay(item.deadline)===date),
      }])))
    })
  },[])

  useEffect(() => {
    let live=true
    const marker={target:uiLanguage,ready:false,revision:languageTransition.currentRevision()}
    languageReadinessRef.current=marker
    document.documentElement.lang = uiLanguage
    document.documentElement.dir = uiDirection(uiLanguage)
    // The native ACK includes local tray-menu submission, not OS rendering.
    Promise.all([command('set_interface_language',uiLanguage),document.fonts?.ready||Promise.resolve()])
      .then(()=>{if(live && languageReadinessRef.current===marker)marker.ready=true})
      .catch(()=>{if(live && languageReadinessRef.current===marker)languageTransition.cancel(marker.revision)})
    return()=>{live=false}
  }, [uiLanguage])

  useEffect(() => {
    const page = pageContentRef.current
    if (!page) return undefined
    page.addEventListener('touchmove', updateCalendarSwipe, { passive: false })
    return () => {
      page.removeEventListener('touchmove', updateCalendarSwipe)
      page.classList.remove('calendar-gesture-locked')
    }
  }, [activePage])

  // Trackpad/mouse-wheel horizontal swipe navigation for desktop WebView2
  // (Windows). macOS touchpads also produce horizontal wheel events.
  useEffect(() => {
    const page = pageContentRef.current
    if (!page) return undefined

    let wheelAccumulator = 0
    let wheelTimer = null
    const WHEEL_THRESHOLD = 120
    const WHEEL_RESET_MS = 400

    function handleCalendarWheel(event) {
      // Only handle horizontal wheel events (trackpad horizontal swipe)
      if (Math.abs(event.deltaX) < Math.abs(event.deltaY) * 1.5) return
      // Don't intercept when interacting with form elements
      if (event.target.closest('input, select, textarea, a')) return
      // Don't intercept when popover is open
      if (calendarPopover) return

      wheelAccumulator += event.deltaX
      window.clearTimeout(wheelTimer)

      if (Math.abs(wheelAccumulator) >= WHEEL_THRESHOLD) {
        const direction = wheelAccumulator > 0 ? 1 : -1
        wheelAccumulator = 0
        suppressCalendarClickUntilRef.current = Date.now() + 400
        moveCalendar(direction)
      }

      wheelTimer = window.setTimeout(() => {
        wheelAccumulator = 0
      }, WHEEL_RESET_MS)
    }

    // Only add wheel listener when on calendar page
    if (activePage === 'calendar') {
      page.addEventListener('wheel', handleCalendarWheel, { passive: true })
    }

    return () => {
      page.removeEventListener('wheel', handleCalendarWheel)
      window.clearTimeout(wheelTimer)
    }
  }, [activePage, calendarView, calendarPopover])
  useEffect(() => {
    const query = window.matchMedia('(max-width: 720px)')
    const narrow = window.matchMedia('(max-width: 1100px)')
    const updateLayout = () => {
      setCompactCalendarLayout(query.matches)
      setNarrowTimeline(narrow.matches)
    }
    updateLayout()
    query.addEventListener('change', updateLayout)
    narrow.addEventListener('change', updateLayout)
    return () => {
      query.removeEventListener('change', updateLayout)
      narrow.removeEventListener('change', updateLayout)
    }
  }, [])

  useEffect(() => {
    // A deep link and the normal page reset must never scroll against each other.
    if (desktopUpdateSettingsRequested.current && desktopUpdateSettingsRef.current) {
      desktopUpdateSettingsRequested.current = false
      focusDesktopUpdateSettings(desktopUpdateSettingsRef.current)
      return
    }
    pageContentRef.current?.scrollTo({ top: 0, left: 0, behavior: 'auto' })
  }, [activePage, favoriteManagerOpen])

  useLayoutEffect(() => {
    if (activePage !== 'calendar' || calendarView !== 'month' || !compactCalendarLayout) {
      return undefined
    }
    const clearAvailableHeight = () => {
      const page = pageContentRef.current
      page?.style.removeProperty('--month-expanded-height')
      page?.style.removeProperty('--month-expanded-row-height')
    }
    const updateAvailableHeight = () => {
      const page = pageContentRef.current
      const surface = calendarAnimatedSurfaceRef.current
      if (!page || !surface) return
      const pageBounds = page.getBoundingClientRect()
      const surfaceBounds = surface.getBoundingClientRect()
      const mainBounds = surface.closest('.teaching-calendar-main')?.getBoundingClientRect()
      const trailingSpace = Math.max(0, (mainBounds?.bottom || surfaceBounds.bottom) - surfaceBounds.bottom)
      const pageBottomPadding = Number.parseFloat(getComputedStyle(page).paddingBottom) || 0
      const available = Math.max(
        320,
        Math.min(
          page.clientHeight - pageBottomPadding,
          pageBounds.bottom - pageBottomPadding - surfaceBounds.top - trailingSpace,
        ),
      )
      const handleHeight = 28
      const monthMetrics = expandedMonthGridMetrics(Math.max(0, available - handleHeight))
      const collapsedHeight = 368
      page.style.setProperty(
        '--month-expanded-height',
        `${Math.max(collapsedHeight, monthMetrics.height + handleHeight)}px`,
      )
      page.style.setProperty('--month-expanded-row-height', `${monthMetrics.rowHeight}px`)
    }
    updateAvailableHeight()
    let resizeFrame = 0
    const handleResize = () => {
      window.cancelAnimationFrame(resizeFrame)
      resizeFrame = window.requestAnimationFrame(updateAvailableHeight)
    }
    window.addEventListener('resize', handleResize)
    return () => {
      window.removeEventListener('resize', handleResize)
      window.cancelAnimationFrame(resizeFrame)
      clearAvailableHeight()
    }
  }, [activePage, calendarDate, calendarMotion, calendarView, compactCalendarLayout])

  useLayoutEffect(() => {
    if (activePage !== 'calendar' || calendarView !== 'month' || compactCalendarLayout) {
      return undefined
    }
    const clearDesktopMonthMetrics = () => {
      const surface = calendarAnimatedSurfaceRef.current
      surface?.style.removeProperty('--desktop-month-grid-height')
      surface?.style.removeProperty('--desktop-month-row-height')
    }
    const updateDesktopMonthMetrics = () => {
      const page = pageContentRef.current
      const surface = calendarAnimatedSurfaceRef.current
      if (!page || !surface) return
      const pageBounds = page.getBoundingClientRect()
      const surfaceBounds = surface.getBoundingClientRect()
      const pageBottomPadding = Number.parseFloat(getComputedStyle(page).paddingBottom) || 0
      const availableHeight = Math.max(
        0,
        Math.floor(pageBounds.bottom - pageBottomPadding - surfaceBounds.top - page.scrollTop - 16),
      )
      const metrics = desktopMonthGridMetrics(availableHeight)
      surface.style.setProperty('--desktop-month-grid-height', `${metrics.height}px`)
      surface.style.setProperty('--desktop-month-row-height', `${metrics.cellHeight}px`)
      setDesktopMonthEventRows((current) => (
        current === metrics.maximumEventRows ? current : metrics.maximumEventRows
      ))
    }
    updateDesktopMonthMetrics()
    let resizeFrame = 0
    const handleResize = () => {
      window.cancelAnimationFrame(resizeFrame)
      resizeFrame = window.requestAnimationFrame(updateDesktopMonthMetrics)
    }
    window.addEventListener('resize', handleResize)
    return () => {
      window.removeEventListener('resize', handleResize)
      window.cancelAnimationFrame(resizeFrame)
      clearDesktopMonthMetrics()
    }
  }, [activePage, calendarMonthKey, calendarMotion, calendarView, compactCalendarLayout])

  useLayoutEffect(() => {
    if (activePage !== 'calendar' || compactCalendarLayout || calendarView === 'year') return undefined
    const page = pageContentRef.current
    const surface = calendarAnimatedSurfaceRef.current
    if (!page || !surface) return undefined
    let frame = 0
    const measure = () => {
      const padding = Number.parseFloat(getComputedStyle(page).paddingBottom) || 0
      // Use the content's natural position, not its animated/scrolled position.
      // This keeps the viewport stable when the outer page is already scrolled.
      const available = page.getBoundingClientRect().bottom - padding
        - surface.getBoundingClientRect().top - page.scrollTop - 16
      surface.style.setProperty('--desktop-calendar-viewport-height', `${Math.max(200, Math.floor(available))}px`)
      const header = surface.querySelector('.time-day-head')
      if (header) surface.style.setProperty('--time-day-header-height', `${header.getBoundingClientRect().height}px`)
    }
    const scheduleMeasure = () => {
      window.cancelAnimationFrame(frame)
      frame = window.requestAnimationFrame(measure)
    }
    measure()
    // No per-scroll React updates. Observe geometry for wrapping, language,
    // font scaling and notices arriving above the calendar after a refresh.
    const observer = typeof ResizeObserver === 'function' ? new ResizeObserver(scheduleMeasure) : null
    for (const element of [page, surface.closest('.teaching-calendar-main'), surface.querySelector('.time-day-head')]) {
      if (element) observer?.observe(element)
    }
    window.addEventListener('resize', scheduleMeasure)
    return () => {
      observer?.disconnect()
      window.removeEventListener('resize', scheduleMeasure)
      window.cancelAnimationFrame(frame)
    }
  }, [activePage, calendarScrollSurfaceKey, calendarView, compactCalendarLayout, uiLanguage])

  useEffect(() => () => {
    window.clearTimeout(monthExpansionTimerRef.current)
    window.clearTimeout(yearClickTimerRef.current)
    deadlinePreheatEnabledRef.current = false
    window.clearTimeout(deadlinePreheatTimerRef.current)
  }, [])

  useEffect(() => {
    if (clearConfirmationOpen) {
      clearCancelButtonRef.current?.focus()
    }
  }, [clearConfirmationOpen])

  useEffect(() => {
    let cancelled = false
    const revision = credentialStateRevision.current
    const clearRevision = localDataClearRevision.current

    Promise.allSettled([
      command('get_metadata'),
      command('load_saved_settings'),
      command('load_saved_schedule'),
      command('load_course_deletions'),
    ]).then(([metadataResult, settingsResult, scheduleResult, courseEditsResult]) => {
      if (cancelled) return
      const nextMetadata = metadataResult.status === 'fulfilled'
        ? metadataResult.value
        : {
            campuses: [{ id: '01', name: '西土城' }],
            slots: FALLBACK_SLOTS,
            default_term_id: '',
            default_term_start_date: '',
            supports_calendar_import: false,
          }
      setMetadata(nextMetadata)

      if (clearRevision !== localDataClearRevision.current) {
        setSettingsLoaded(true)
        return
      }

      const savedData = settingsResult.status === 'fulfilled' ? settingsResult.value : {}
      const cachedSchedule = scheduleResult.status === 'fulfilled' ? scheduleResult.value : null
      const nextSettings = startupSettingsToState(savedData, nextMetadata, cachedSchedule)
      if (cachedSchedule && (
        !nextSettings.automaticTermDetectionEnabled
        || (cachedSchedule.term_id === nextSettings.termId
          && isValidTermStartDate(cachedSchedule.term_start_date))
      )) {
        setSchedule(cachedSchedule)
      }

      if (settingsResult.status === 'rejected') {
        setError(normalizeError(settingsResult.reason))
      } else if (scheduleResult.status === 'rejected') {
        setError(normalizeError(scheduleResult.reason))
      }

      const savedCredential = savedCredentialSnapshot(nextSettings)
      savedCredentialState.current = savedCredential
      if (courseEditsResult.status === 'fulfilled') {
        setCourseDeletions(courseEditsResult.value?.deletions || [])
      } else {
        setError(normalizeError(courseEditsResult.reason))
      }
      if (revision === credentialStateRevision.current) {
        setSettings(nextSettings)
        setQueryCampusId(nextSettings.campusId)
        setMinSeats(Number(nextSettings.defaultMinSeats) || 0)
      } else {
        setSettings((current) => ({
          ...current,
          hasSavedPassword: accountHasSavedPassword(current.account, savedCredential),
          hasSavedTeachingCloudPassword: current.account.trim() === savedCredential.account
            && savedCredential.hasSavedTeachingCloudPassword,
        }))
      }
      setSettingsLoaded(true)
    }).catch((loadError) => {
      if (!cancelled) {
        setError(normalizeError(loadError))
        setSettingsLoaded(true)
      }
    })

    return () => {
      cancelled = true
    }
  }, [])

  useEffect(() => {
    return () => {
      calendarMotionEpochRef.current += 1
      window.clearTimeout(calendarMotionTimerRef.current)
      calendarPendingTransitionRef.current = null
      calendarOutgoingSurfaceRef.current?.remove()
      window.cancelAnimationFrame(monthExpansionFrameRef.current)
      monthExpansionEpochRef.current += 1
    }
  }, [])

  useLayoutEffect(() => {
    if (activePage !== 'calendar') {
      commitPendingCalendarIntent()
      cancelMonthSettle()
    } else if (calendarView !== 'month') {
      cancelMonthSettle()
    }
  }, [activePage, calendarView])

  useEffect(() => {
    const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)')
    const handleChange = () => {
      if (!reducedMotion.matches) return
      commitPendingCalendarIntent()
      cancelMonthSettle()
      clearMonthDragVisual(calendarAnimatedSurfaceRef.current)
    }
    reducedMotion.addEventListener('change', handleChange)
    return () => reducedMotion.removeEventListener('change', handleChange)
  }, [])

  useEffect(() => {
    if (!hasTauriRuntime()) return undefined

    let unlistenNavigate = null
    let unlistenHideNotice = null

    listen('tray:navigate', (event) => {
      if (['planner', 'calendar', 'courses', 'query', 'settings'].includes(event.payload)) {
        setActivePage(event.payload)
      }
    }).then((dispose) => {
      unlistenNavigate = dispose
    })

    listen('tray:hide-notice', (event) => {
      setError(String(event.payload || '窗口已隐藏，应用仍在系统托盘运行。'))
    }).then((dispose) => {
      unlistenHideNotice = dispose
    })

    return () => {
      if (unlistenNavigate) unlistenNavigate()
      if (unlistenHideNotice) unlistenHideNotice()
    }
  }, [])

  useEffect(() => {
    if (!hasTauriRuntime()) return undefined

    // An update is just a signal. Re-read the account-scoped copy and ignore
    // responses superseded by a newer tray update, account change or edit.
    let request = 0
    let disposed = false
    const release = listen('schedule:updated', async ({payload}) => {
      const scope = payload?.account_scope
      if (disposed || !isValidAccountScope(scope)) return
      const id = ++request
      const owner = localDataClearRevision.current
      const edit = courseEditRevisionRef.current
      try {
        const latest = await command('load_saved_schedule_for_scope', {account_scope: scope})
        if (disposed || id !== request || owner !== localDataClearRevision.current ||
            edit !== courseEditRevisionRef.current || !latest) return
        setSchedule(latest)
      } catch {
        // A retired account's event must not clear the replacement schedule.
      }
    })
    return () => { disposed = true; void release.then(unlisten => unlisten()) }
  }, [])

  useEffect(() => {
    const timer = window.setTimeout(
      () => setNow(new Date()),
      msUntilNextShanghaiMidnight(),
    )
    return () => window.clearTimeout(timer)
  }, [todayDate])

  useEffect(() => {
    if (!settings.weatherEnabled) {
      weatherRevisionRef.current += 1
      weatherRequestRef.current = null
      setWeather(null)
      setWeatherLoading(false)
      setWeatherError('')
      return undefined
    }
    void loadWeather(queryCampusId)
    return () => {
      weatherRevisionRef.current += 1
    }
  }, [queryCampusId, settings.weatherEnabled, todayDate])

  useEffect(() => {
    setCustomDeadlinesByDate({})
    setCustomDeadlinesErrorByDate({})
    setCustomDeadlinesLoadingDate('')
    requestedCalendarSupplementRanges.current = new Set(
      [...requestedCalendarSupplementRanges.current]
        .filter((key) => !String(key).startsWith('custom-deadlines:')),
    )
  }, [settings.customDeadlinesEnabled, settings.customDeadlinesUrl])

  useEffect(() => {
    const plan = settingsLoaded
      ? deadlinePreheatPlan(settings, `${todayYear}-01-01`)
      : null
    deadlinePreheatEnabledRef.current = Boolean(plan)
    window.clearTimeout(deadlinePreheatTimerRef.current)
    if (!plan) return undefined

    void preheatDeadlineCalendar(plan)
    return () => window.clearTimeout(deadlinePreheatTimerRef.current)
  }, [
    builtInDeadlineSourcesActive,
    settingsLoaded,
    todayYear,
  ])

  // Calendar network work is owned by this background controller. Navigation
  // only updates calendarDateRef and finishes the current visual transition;
  // the controller observes/coalesces the new target afterwards and fills the
  // local maps. No view or active-page state participates in this lifecycle.
  useEffect(() => {
    if (!settingsLoaded) return undefined
    let stopped = false
    let observedDate = ''
    let pendingTimer = 0

    const refreshHolidays = (targetYear) => {
      if (stopped || clearingDataRef.current) return
      const currentYear = Number(shanghaiDateString().slice(0, 4))
      for (const year of holidayYearsForView(targetYear, currentYear)) {
        void holidayLoader.load(year, currentYear)
      }
    }
    const resumeHolidays = () => {
      if (document.visibilityState !== 'visible') return
      setNow(new Date())
      refreshHolidays(Number(calendarDateRef.current.slice(0, 4)))
    }
    window.addEventListener('focus', resumeHolidays)
    window.addEventListener('online', resumeHolidays)
    document.addEventListener('visibilitychange', resumeHolidays)

    const refreshTarget = async (periodic = false) => {
      if (stopped) return
      const targetDate = calendarDateRef.current
      const target = dateFromString(targetDate)
      if (Number.isNaN(target.getTime())) return
      const targetYear = target.getFullYear()
      refreshHolidays(targetYear)
      if (settings.almanacEnabled) void loadAlmanac(targetDate, periodic)

      const startDate = `${targetYear}-01-01`
      const endDate = `${targetYear}-12-31`
      if (periodic) invalidateCalendarSupplementRange(startDate, endDate)
      await loadCalendarSupplements(
        startDate,
        endDate,
        builtInDeadlineSourcesActive,
        periodic,
      )
    }

    const queueObservedDate = () => {
      const targetDate = calendarDateRef.current
      if (targetDate === observedDate) return
      observedDate = targetDate
      window.clearTimeout(pendingTimer)
      pendingTimer = window.setTimeout(() => void refreshTarget(false), 320)
    }

    queueObservedDate()
    const observer = window.setInterval(queueObservedDate, 100)
    const periodicRefresh = window.setInterval(
      () => void refreshTarget(true),
      DEADLINE_SOURCE_REFRESH_MS,
    )
    return () => {
      stopped = true
      almanacRevisionRef.current += 1
      window.clearTimeout(pendingTimer)
      window.clearInterval(observer)
      window.clearInterval(periodicRefresh)
      window.removeEventListener('focus', resumeHolidays)
      window.removeEventListener('online', resumeHolidays)
      document.removeEventListener('visibilitychange', resumeHolidays)
    }
  }, [
    calendarSupplementRevision,
    builtInDeadlineSourcesActive,
    settings.almanacEnabled,
    settings.customDeadlinesEnabled,
    settings.customDeadlinesUrl,
    settingsLoaded,
    todayYear,
  ])

  useEffect(() => {
    const todayVisible = calendarView === 'day'
      ? calendarDate === todayDate
      : calendarView === 'week'
        && startOfWeekMonday(calendarDate) === startOfWeekMonday(todayDate)
    if (activePage !== 'calendar' || !todayVisible) {
      return undefined
    }

    setNow(new Date())
    const timer = window.setInterval(() => setNow(new Date()), 60000)
    return () => window.clearInterval(timer)
  }, [activePage, calendarDate, calendarView, todayDate])

  useEffect(() => {
    if (activePage !== 'planner') return
    let timer
    function update() {
      window.clearTimeout(timer)
      const current = new Date()
      setNow(current)
      if (skipPast && !isForecast) {
        timer = window.setTimeout(update, 60000 - current.getTime() % 60000)
      }
    }
    update()
    document.addEventListener('visibilitychange', update)
    window.addEventListener('focus', update)
    return () => {
      window.clearTimeout(timer)
      document.removeEventListener('visibilitychange', update)
      window.removeEventListener('focus', update)
    }
  }, [activePage, skipPast, isForecast])

  useEffect(() => {
    if (!calendarPopover) return undefined

    const closePopover = (event) => {
      // Only a primary (left) click outside should dismiss; right-click
      // (context menu) and middle-click must not close the popover.
      if (event.button !== 0) return
      if (calendarPopoverRef.current?.contains(event.target)) {
        return
      }
      setCalendarPopover(null)
    }

    window.addEventListener('pointerdown', closePopover)
    return () => window.removeEventListener('pointerdown', closePopover)
  }, [calendarPopover])

  useEffect(() => {
    if (!favoriteManagerOpen) return undefined
    const closeOnEscape = (event) => {
      if (event.key === 'Escape') setFavoriteManagerOpen(false)
    }
    window.addEventListener('keydown', closeOnEscape)
    return () => window.removeEventListener('keydown', closeOnEscape)
  }, [favoriteManagerOpen])

  const slotMeta = metadata.slots?.length ? metadata.slots : FALLBACK_SLOTS
  const courses = useMemo(() => (schedule ? schedule.courses : []), [schedule])
  const activeTermStartDate = schedule?.term_start_date || settings.termStartDate
  const personalLookup = useMemo(() => createScheduleLookup(courses, activeTermStartDate), [courses, activeTermStartDate])
  const scheduleLookup = useMemo(() => overlayLookup(personalLookup, sharedLibrary.records), [personalLookup, sharedLibrary.records])
  const sharedCount = sharedLibrary.records.filter(entry => entry.enabled).length
  const calendarDayMap = useMemo(
    () => buildCalendarDayMap(calendarHolidayItems),
    [calendarHolidayItems],
  )
  const calendarItemsFor = (dateString) => calendarDayMap.get(dateString) || []
  const enabledDeadlineTypes = {
    competition: settings.competitionDeadlinesEnabled,
    conference: settings.conferenceDeadlinesEnabled,
    journal_special_issue: settings.conferenceDeadlinesEnabled,
    school_notice: settings.schoolContestNoticesEnabled,
    summer_camp: settings.summerCampDeadlinesEnabled,
    pre_admission: settings.summerCampDeadlinesEnabled,
    hackathon: settings.hackathonDeadlinesEnabled,
    custom: settings.customDeadlinesEnabled,
  }
  const favoriteDeadlineKeys = useMemo(
    () => new Set(favoriteDeadlines.map((item) => favoriteDeadlineKey(item))),
    [favoriteDeadlines],
  )
  const favoritesByDate = useMemo(() => indexFavoriteDeadlinesByDate(favoriteDeadlines), [favoriteDeadlines])
  const isFavoriteDeadline = (item) => favoriteDeadlineKeys.has(favoriteDeadlineKey(item))
  const toggleFavoriteDeadline = (item) => {
    setFavoriteDeadlines((current) => {
      const key = favoriteDeadlineKey(item)
      const without = current.filter((favorite) => favoriteDeadlineKey(favorite) !== key)
      return without.length === current.length
        ? normalizeFavoriteDeadlines([...current, item])
        : normalizeFavoriteDeadlines(without)
    })
  }
  const enabledDeadlineItemsFor = (dateString) => {
    const merged = new Map()
    ;(deadlinesByDate[dateString]?.items || [])
      .filter((item) => deadlineItemEnabled(item, enabledDeadlineTypes))
      .forEach((item) => merged.set(favoriteDeadlineKey(item), item))
    if (settings.customDeadlinesEnabled) {
      ;(customDeadlinesByDate[dateString]?.items || [])
        .forEach((item) => merged.set(favoriteDeadlineKey(item), item))
    }
    for (const item of favoritesByDate.get(dateString) || []) merged.set(favoriteDeadlineKey(item), item)
    return [...merged.values()].sort((left, right) => (
      left.primary_deadline.localeCompare(right.primary_deadline)
        || left.name.localeCompare(right.name)
    ))
  }
  const supplementalEntriesFor = (dateString) => {
    const assignments = (assignmentsByDate[dateString]?.items || []).map((item) => ({
      key: `assignment-${courseActivityKey(item)}`,
      type: 'assignment',
      label: item.title,
      subtitle: item.course_name || '',
      time: deadlineClock(item.deadline, t('时间待定')),
      assignmentItem: item,
    }))
    const schoolNotices = []
    const otherDeadlines = []
    for (const item of enabledDeadlineItemsFor(dateString)) {
      const schoolNotice = item.source_type === 'school_notice'
      const entry = {
        type: calendarDeadlineVisualKind(item),
        ...(schoolNotice ? {} : { deadlineType: item.event_type }),
        label: item.name,
        subtitle: item.organizer || '',
        time: publicDeadlineClock(item.primary_deadline, t('时间待定')),
        url: item.official_url || '',
        deadlineItem: item,
        favorite: isFavoriteDeadline(item),
      }
      const destination = schoolNotice ? schoolNotices : otherDeadlines
      destination.push({ key: `${entry.type}-${item.id}-${item.primary_deadline}`, ...entry })
    }
    return [...assignments, ...schoolNotices, ...otherDeadlines]
  }
  const allDayEntriesByDate = new Map()
  const allDayEntriesFor = (dateString) => {
    if (!allDayEntriesByDate.has(dateString)) {
      allDayEntriesByDate.set(dateString, [
        ...calendarItemsFor(dateString).map((item) => ({
          key: `calendar-${item.type}-${item.name}`,
          type: item.type,
          label: `${t(item.type === 'holiday' ? '休' : '班')} ${item.name}`,
          subtitle: '',
          time: '',
        })),
        ...activityEntriesFor(dateString).filter(item => !item.activity.start),
        ...supplementalEntriesFor(dateString),
        ...calendarStateFor(dateString).dayCourses
          .filter(course => course.event_kind === 'exam' && !courseTimeBounds(course, slotMeta).timed)
          .map(course => ({ key: `exam-${course.id}`, type: 'exam', course, label: course.name,
            subtitle: [course.room, examTimeNote(course.time_range, dateString)].filter(Boolean).join(' · '), time: t('无时间') })),
      ])
    }
    return allDayEntriesByDate.get(dateString)
  }
  const plannerWeekState = useMemo(
    () => canUsePersonalSchedule ? personalLookup.stateFor(roomDate) : getWeekState([], settings.termStartDate, roomDate),
    [canUsePersonalSchedule, personalLookup, settings.termStartDate, roomDate],
  )
  const calendarWeekState = useMemo(
    () => scheduleLookup.stateFor(calendarDate),
    [scheduleLookup, calendarDate],
  )
  const busySlots = useMemo(
    () => (usePersonalSchedule ? plannerWeekState.busySlots : []),
    [usePersonalSchedule, plannerWeekState.busySlots],
  )
  const pastSlots = useMemo(() => pastClassroomSlots(slotMeta,now,skipPast,isForecast),
    [slotMeta,now,skipPast,isForecast])
  useEffect(() => {
    if (todaySlots.some(slot => pastSlots.has(slot))) setTodaySlots(todaySlots.filter(slot => !pastSlots.has(slot)))
  }, [todaySlots,pastSlots])
  const freeSlots = useMemo(
    () => slotMeta.map(slot => slot.index).filter(slot => !busySlots.includes(slot) && !pastSlots.has(slot)),
    [busySlots, slotMeta, pastSlots],
  )
  // Today and future dates have independent selections. Always remove newly
  // busy periods before matching, even if the timetable finished loading late.
  const selectedSlots = useMemo(() => (isForecast ? forecastSlots ?? freeSlots.slice(0, 1) : todaySlots)
    .filter(slot => freeSlots.includes(slot)), [isForecast,forecastSlots,todaySlots,freeSlots])
  const setSelectedSlots = isForecast ? setForecastSlots : setTodaySlots
  const buildings = useMemo(() => {
    const configuredBuildings = buildingsForCampus(queryCampusId)
    if (isForecast) return [...new Set([...configuredBuildings,...(forecast.rooms || []).map(room=>room.building)])]
    if (configuredBuildings.length) return configuredBuildings
    const names = [...new Set((classrooms?.rooms || []).map((room) => room.building))]
    return names.sort((a, b) => a.localeCompare(b, 'zh-Hans-CN'))
  }, [classrooms, queryCampusId, isForecast, forecast.rooms])
  const filteredRooms = useMemo(() => {
    if (!selectedSlots.length) return []
    const rows = isForecast ? forecast.rooms : classrooms?.rooms
    return (rows || [])
      .filter(room => !selectedBuildings.length || selectedBuildings.includes(room.building))
      .filter(room => !room.size || room.size >= minSeats)
      .filter(room => isForecast ? forecastMatch(room,selectedSlots) === '空闲'
        : selectedSlots.every(slot => room.available_slots.includes(slot)))
      .sort((a,b) => a.building.localeCompare(b.building,'zh-Hans-CN') || a.room.localeCompare(b.room,'zh-Hans-CN'))
  }, [classrooms, minSeats, selectedBuildings, selectedSlots, isForecast, forecast.rooms])
  const selectedRanges = slotsToRanges(selectedSlots, slotMeta)
  const needsBuildingSelection = !isForecast && buildings.length > 0 && selectedBuildings.length === 0
  const needsSlotSelection = selectedSlots.length === 0
  const visibleCalendarDays = useMemo(() => {
    if (calendarView === 'day') return [calendarDate]
    if (calendarView === 'week') {
      const start = startOfWeekMonday(calendarDate)
      return Array.from({ length: 7 }, (_, index) => addDays(start, index))
    }
    if (calendarView === 'month') return buildMonthDays(calendarDate)
    return []
  }, [calendarDate, calendarView])
  const calendarDayStates = useMemo(() => new Map(visibleCalendarDays.map(date => [
    date, date === calendarDate ? calendarWeekState : scheduleLookup.stateFor(date),
  ])), [calendarDate, calendarWeekState, scheduleLookup, visibleCalendarDays])
  const periodsByCourse = useMemo(() => {
    const entries = new Map()
    if (calendarView === 'day' || calendarView === 'week') {
      for (const {dayCourses} of calendarDayStates.values()) {
        for (const course of dayCourses) {
          const periods = coursePeriodEnds(course, slotMeta)
          if (periods.length > 1) entries.set(course, {
            breaks: periods.slice(0, -1).map(period => period.minute),
            ends: periods.map(period => period.end),
          })
        }
      }
    }
    return entries
  }, [calendarDayStates, calendarView, slotMeta])
  const calendarStateFor = (date) => calendarDayStates.get(date) || scheduleLookup.stateFor(date)
  const deadlineMomentGroups=useMemo(()=>courseDeadlineMomentGroups(sharedCourseData),[sharedCourseData.assignments,sharedCourseData.qm])
  const pickProps = (entry, date, passive) =>
    picking.props(calendarItem(entry, date, activeTermStartDate, slotMeta), passive)
  function renderActivity(entry) {
    return <button key={entry.key} type="button" data-activity-id={entry.activity.id} className="personal-activity-row"
      {...pickProps(entry, entry.activity.date)} onClick={() => openActivity(entry.activity)}>
      <strong>{entry.label}</strong>
      <span>{[entry.time, entry.subtitle].filter(Boolean).join(' · ')}</span>
    </button>
  }
  const pickOptions = picking.picker ? calendarOptions([
    ...calendarStateFor(picking.picker).dayCourses.map(course => ({course})),
    ...activityEntriesFor(picking.picker),
    ...supplementalEntriesFor(picking.picker),
    ...deadlineMomentGroups.filter(group => group.date === picking.picker).flatMap(group => group.items),
  ], picking.picker, activeTermStartDate, slotMeta) : []
  const pickedCount = t('已选 {count} 项', {count:picking.items.length})
  function previewPicked() {
    picking.setPicker(null)
    setCalendarPopover(null)
    try {
      const preview = calendarShare(picking.items, activeTermStartDate, t)
      setSharingOpen({preview, schedule})
    } catch (error) {
      setSharingOpen({error, schedule})
    }
  }
  const visibleDeadlineMoments=useMemo(()=>deadlineMomentGroups.filter(group=>visibleCalendarDays.includes(group.date)),[deadlineMomentGroups,visibleCalendarDays])
  const selectedDeadlineGroup=useMemo(()=>{
    if(!calendarDeadlineGroup)return null
    const groups=deadlineMomentGroups.filter(group=>calendarDeadlineGroup.keys.includes(group.key))
    return groups.length?{...groups[0],items:groups.flatMap(group=>group.items)}:null
  },[calendarDeadlineGroup,deadlineMomentGroups])
  const courseTimelineHours = useMemo(() => academicTimelineHours(courses, visibleCalendarDays, slotMeta, activeTermStartDate),
    [courses, visibleCalendarDays, slotMeta, activeTermStartDate])
  const { hours: timelineHours, lanes: timeLanes } = useMemo(() =>
    calendarTimeLayout(calendarDayStates, activitiesByDate, slotMeta, courseTimelineHours, visibleDeadlineMoments, narrowTimeline),
  [calendarDayStates, activitiesByDate, slotMeta, courseTimelineHours, visibleDeadlineMoments, narrowTimeline])
  const calendarHours = useMemo(() => Array.from({ length: timelineHours.end - timelineHours.start + 1 }, (_, i) => timelineHours.start + i), [timelineHours])
  const calendarBreakMinutes = useMemo(() => timelineBreakMinutes(
    [...periodsByCourse.values()].map(entry => entry.breaks), timelineHours.start * 60, timelineHours.end * 60,
  ), [periodsByCourse, timelineHours])
  const calendarSlotBoundaryMinutes = useMemo(() => nonHourlyCourseBoundaryMinutes(slotMeta, timelineHours.start * 60, timelineHours.end * 60), [slotMeta, timelineHours])
  const calendarYear = dateFromString(calendarDate).getFullYear()
  const calendarYearMonths = useMemo(() => {
    if (calendarView !== 'year') return []
    const formatter = new Intl.DateTimeFormat(uiDateLocale(uiLanguage), { month: 'long', calendar: 'gregory' })
    return Array.from({ length: 12 }, (_, monthIndex) => ({
      monthIndex,
      label: formatter.format(new Date(calendarYear, monthIndex, 1)),
      days: buildMiniMonthDays(calendarYear, monthIndex),
    }))
  }, [calendarView, calendarYear, uiLanguage])
  const calendarDetailCourse = calendarWeekState.dayCourses[0] || null
  const calendarHeaderTitle = formatUiCalendarTitle(calendarDate, calendarView, uiLanguage)
  const calendarWeekContext = [
    formatUiCalendarWeek(calendarDate, uiLanguage),
    formatUiTeachingWeek(calendarWeekState.weekNumber, uiLanguage),
  ].join(' · ')
  // Use the same merged entry path as the rendered all-day cells so a custom
  // item or a locally persisted favorite can create the row even when every
  // corresponding remote-source switch is off.
  const visibleAllDayItems = visibleCalendarDays.reduce((count, dateString) => (
    calendarView === 'day' || calendarView === 'week' ? count + allDayEntriesFor(dateString).length : count
  ), 0)
  const calendarPopoverState = useMemo(() => (
    calendarPopover
      ? scheduleLookup.stateFor(calendarPopover.date)
      : null
  ), [calendarPopover, scheduleLookup])
  const currentTimeLine = useMemo(() => {
    // Show the time line when today is visible: day view always, week view
    // when the current week includes today (matches the native clients).
    const todayVisible = calendarView === 'day'
      ? calendarDate === todayDate
      : calendarView === 'week' && visibleCalendarDays.includes(todayDate)
    if (!todayVisible) return null
    const minutes = now.getHours() * 60 + now.getMinutes()
    const visibleStart = timelineHours.start * 60
    const visibleEnd = timelineHours.end * 60
    if (minutes < visibleStart || minutes > visibleEnd) return null
    return {
      minute: minutes,
      top: ((minutes - visibleStart) / (visibleEnd - visibleStart)) * 100,
    }
  }, [calendarDate, calendarView, now, todayDate, visibleCalendarDays, timelineHours])

  useEffect(() => {
    if (settingsSaving
      || !settingsLoaded
      || !settings.account.trim()
      || !settings.hasSavedPassword) {
      return
    }
    if (!settings.automaticTermDetectionEnabled) {
      autoFetchedScheduleKey.current = ''
      return
    }
    const requestTerm = scheduleRequestTerm(settings)
    const refreshKey = `${settings.account.trim()}\u001f${requestTerm.termId}`
    if (autoFetchedScheduleKey.current === refreshKey) return
    autoFetchedScheduleKey.current = refreshKey
    void loadSchedule().then((succeeded) => {
      if (!succeeded && autoFetchedScheduleKey.current === refreshKey) {
        autoFetchedScheduleKey.current = ''
      }
    })
  }, [
    settings.account,
    settings.automaticTermDetectionEnabled,
    settings.hasSavedPassword,
    settingsLoaded,
    settingsSaving,
    todayDate,
  ])

  function updateSetting(field, value) {
    if(field==='uiLanguage'){languageTransition.request(value);return}
    updateSettingImmediately(field,value)
  }

  function updateSettingImmediately(field, value) {
    setSettingsSaved(false)
    if (['dailyCourseNotificationsEnabled', 'dailyCourseNotificationMinutes', 'courseRemindersEnabled', 'courseReminderMinutes'].includes(field)) {
      setReminderSettingsStatus('')
    }
    if (['account', 'password', 'teachingCloudPassword', 'clearTeachingCloudPassword'].includes(field)) {
      credentialStateRevision.current += 1
    }
    setSettings((current) => {
      return settingsWithCredentialDraft(current, field, value, savedCredentialState.current)
    })
  }

  async function setQMplusEnabled(enabled) {
    if (!settingsLoaded || qmplusFeatureWork.current !== null) return
    const revision = ++qmplusFeatureRevision.current
    const clearRevision = localDataClearRevision.current
    if (!enabled) setSettings(current => ({ ...current, qmplusEnabled: false }))
    setQMplusFeatureSaving(true)
    const work = command('set_qmplus_enabled', { enabled })
    qmplusFeatureWork.current = work
    try {
      const saved = await work
      if (revision === qmplusFeatureRevision.current && clearRevision === localDataClearRevision.current) {
        setSettings(current => ({ ...current, qmplusEnabled: Boolean(saved.qmplus_enabled) }))
      }
    } catch {
      if (revision === qmplusFeatureRevision.current && clearRevision === localDataClearRevision.current) {
        setError('无法保存本地偏好。')
      }
    } finally {
      if (qmplusFeatureWork.current === work) { qmplusFeatureWork.current = null; setQMplusFeatureSaving(false) }
    }
  }

  async function saveReminderSettings() {
    if (settingsSaving || !settingsLoaded) return
    if (!validCourseReminderMinutes(settings.courseReminderMinutes)) {
      setError('请设置 1 至 5 次不重复的课前提醒，每次提前 1 至 1440 分钟。')
      return
    }
    const clearRevision = localDataClearRevision.current
    const minutes = settings.dailyCourseNotificationMinutes
    const enabled = settings.dailyCourseNotificationsEnabled
    setSettingsSaving(true)
    setReminderSettingsStatus('')
    setError('')
    try {
      // Reuse the settings API with the saved account, not an unrelated draft.
      // This is local-only and does not reset automatic timetable refresh keys.
      const saved = savedSettingsToState(await command('load_saved_settings'))
      if (clearRevision !== localDataClearRevision.current) return
      await command('save_saved_settings', reminderSettingsPayload(saved, enabled, minutes,
        settings.courseRemindersEnabled, settings.courseReminderMinutes))
      if (clearRevision !== localDataClearRevision.current) return
      setReminderSettingsStatus('提醒设置已保存')
    } catch (saveError) {
      setError(normalizeError(saveError))
    } finally {
      if (clearRevision === localDataClearRevision.current) setSettingsSaving(false)
    }
  }

  async function saveCurrentSettings() {
    if (settingsSaving || !settingsLoaded || courseEditBusyRef.current) return
    if (!validCourseReminderMinutes(settings.courseReminderMinutes)) {
      setError('请设置 1 至 5 次不重复的课前提醒，每次提前 1 至 1440 分钟。')
      return
    }
    if (!settings.automaticTermDetectionEnabled) {
      const validationError = manualTermValidationError(settings.termId, settings.termStartDate)
      if (validationError) {
        setError(validationError)
        setSettingsSaved(false)
        return
      }
    }
    setError('')
    setSettingsSaved(false)
    setSettingsSaving(true)
    const revision = credentialStateRevision.current
    const clearRevision = localDataClearRevision.current
    const previousSavedCredential = { ...savedCredentialState.current }
    const credentialsMayChange = Boolean(settings.password || settings.teachingCloudPassword
      || settings.clearTeachingCloudPassword || settings.account.trim() !== previousSavedCredential.account)
    if (credentialsMayChange) resetAssignmentCredentialCache()
    if (settings.password || settings.account.trim() !== previousSavedCredential.account) todayAvailability.reset()

    try {
      const data = await command('save_saved_settings', settingsToPayload(settings))
      const nextSettings = savedSettingsToState(data, settings)
      if (clearRevision !== localDataClearRevision.current) return
      const savedCredential = savedCredentialSnapshot(nextSettings)
      const accountChanged = previousSavedCredential.account !== savedCredential.account
      savedCredentialState.current = savedCredential
      if (accountChanged) {
        localDataClearRevision.current += 1
        clearAccountScopedViewState()
      } else if (settings.password || savedCredential.hasSavedPassword !== previousSavedCredential.hasSavedPassword) {
        todayAvailability.reset()
      }
      if (credentialsMayChange || accountChanged) {
        resetAssignmentCredentialCache()
      }
      if (revision !== credentialStateRevision.current) {
        setSettings((current) => ({
          ...current,
          hasSavedPassword: accountHasSavedPassword(current.account, savedCredential),
          hasSavedTeachingCloudPassword: current.account.trim() === savedCredential.account
            && savedCredential.hasSavedTeachingCloudPassword,
        }))
        return
      }
      setSettings(current => ({ ...nextSettings, qmplusEnabled: current.qmplusEnabled }))
      setMinSeats(Number(nextSettings.defaultMinSeats) || 0)
      clearBuildingSelections()
      setSettingsSaved(true)
      if (nextSettings.automaticTermDetectionEnabled) {
        autoFetchedScheduleKey.current = ''
      }
    } catch (saveError) {
      if (clearRevision !== localDataClearRevision.current) return
      if (credentialsMayChange) resetAssignmentCredentialCache()
      if (settings.password) todayAvailability.reset()
      if (saveError.accountScopeCleared) {
        credentialStateRevision.current += 1
        localDataClearRevision.current += 1
        clearAccountScopedViewState()
      }
      if (credentialsMayChange || saveError.accountScopeCleared) {
        const recoveryClearRevision = localDataClearRevision.current
        try {
          const persisted = await command('load_saved_settings')
          if (recoveryClearRevision !== localDataClearRevision.current) return
          const recoveredSettings = savedSettingsToState(persisted)
          const recoveredCredential = savedCredentialSnapshot(recoveredSettings)
          if (savedCredentialState.current.account !== recoveredCredential.account) {
            localDataClearRevision.current += 1
            clearAccountScopedViewState()
          }
          savedCredentialState.current = recoveredCredential
          // A failed save keeps user-entered drafts; only saved-status flags
          // are refreshed from the authoritative credential store.
          setSettings((current) => ({
            ...current,
            hasSavedPassword: accountHasSavedPassword(current.account, recoveredCredential),
            hasSavedTeachingCloudPassword: current.account.trim() === recoveredCredential.account
              && recoveredCredential.hasSavedTeachingCloudPassword,
          }))
          resetAssignmentCredentialCache()
        } catch {
          if (recoveryClearRevision !== localDataClearRevision.current) return
          savedCredentialState.current = { account: '', hasSavedPassword: false, hasSavedTeachingCloudPassword: false }
          localDataClearRevision.current += 1
          clearAccountScopedViewState()
          setSettings((current) => ({ ...current, hasSavedPassword: false, hasSavedTeachingCloudPassword: false }))
        }
      }
      setError(normalizeError(saveError))
    } finally {
      setSettingsSaving(false)
    }
  }

  async function saveTermSettings() {
    if (settingsSaving || !settingsLoaded || courseEditBusyRef.current) return
    if (!settings.automaticTermDetectionEnabled) {
      const validationError = manualTermValidationError(settings.termId, settings.termStartDate)
      if (validationError) {
        setError(validationError)
        return
      }
    }
    const clearRevision = localDataClearRevision.current
    setSettingsSaving(true)
    setSettingsSaved(false)
    setError('')
    try {
      const saved = savedSettingsToState(await command('load_saved_settings'))
      if (clearRevision !== localDataClearRevision.current) return
      await command('save_saved_settings', semesterSettingsPayload(saved, settings))
      if (clearRevision !== localDataClearRevision.current) return
      setSettingsSaved(true)
      autoFetchedScheduleKey.current = ''
    } catch (saveError) {
      if (clearRevision === localDataClearRevision.current) setError(normalizeError(saveError))
    } finally {
      if (clearRevision === localDataClearRevision.current) setSettingsSaving(false)
    }
  }

  function toggleSlot(slotIndex) {
    setSelectedSlots(selectedSlots.includes(slotIndex)
      ? selectedSlots.filter(slot => slot !== slotIndex)
      : [...selectedSlots, slotIndex].sort((a,b)=>a-b))
  }

  function toggleBuilding(building) {
    setSelectedBuildings((current) => (
      current.includes(building)
        ? current.filter((item) => item !== building)
        : [...current, building]
    ))
  }

  function togglePersonalSchedule() {
    const nextValue = !usePersonalSchedule
    setUsePersonalSchedule(nextValue)
    if (nextValue) {
      setSelectedSlots(selectedSlots.filter(slot => !plannerWeekState.busySlots.includes(slot)))
    } else {
      setSelectedSlots([...new Set([...selectedSlots, ...plannerWeekState.busySlots])].sort((a,b)=>a-b))
    }
  }

  function chooseCalendarDate(dateString) {
    if (Date.now() < suppressCalendarClickUntilRef.current) return
    transitionCalendar(dateString, calendarViewRef.current)
  }

  function chooseCalendarDateFromInput(event) {
    const dateString = event.target.value
    if (!dateString || Number.isNaN(dateFromString(dateString).getTime())) {
      event.target.value = calendarDate
      return
    }
    chooseCalendarDate(dateString)
  }

  function stageCalendarTransition(motion) {
    const host = calendarTransitionHostRef.current
    const source = calendarAnimatedSurfaceRef.current
    calendarOutgoingSurfaceRef.current?.remove()
    calendarOutgoingSurfaceRef.current = null
    if (!host || !source
      || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return

    const outgoing = source.cloneNode(true)
    outgoing.classList.remove('calendar-motion-next', 'calendar-motion-previous')
    outgoing.classList.add('calendar-motion-outgoing', `calendar-motion-exit-${motion}`)
    outgoing.setAttribute('aria-hidden', 'true')
    outgoing.inert = true
    outgoing.querySelectorAll('[id]').forEach((element) => element.removeAttribute('id'))
    outgoing.querySelectorAll('button, input, select, textarea, a').forEach((element) => {
      element.tabIndex = -1
    })
    outgoing.style.height = `${source.offsetHeight}px`
    host.append(outgoing)
    outgoing.scrollTop = source.scrollTop
    outgoing.scrollLeft = source.scrollLeft
    calendarOutgoingSurfaceRef.current = outgoing
  }

  function cancelCalendarMotion() {
    calendarMotionEpochRef.current += 1
    window.clearTimeout(calendarMotionTimerRef.current)
    calendarMotionTimerRef.current = null
    calendarPendingTransitionRef.current = null
    calendarOutgoingSurfaceRef.current?.remove()
    calendarOutgoingSurfaceRef.current = null
    setCalendarMotion('')
  }

  function commitCalendarTarget(date, view) {
    if (date !== calendarDateRef.current) {
      calendarDateRef.current = date
      setCalendarDate(date)
    }
    if (view !== calendarViewRef.current) {
      calendarViewRef.current = view
      setCalendarView(view)
    }
  }

  function commitPendingCalendarIntent() {
    const pending = calendarPendingTransitionRef.current
    cancelCalendarMotion()
    if (pending) commitCalendarTarget(pending.date, pending.view)
  }

  function startCalendarMotion(motion) {
    if (!motion || window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      cancelCalendarMotion()
      return
    }
    const epoch = ++calendarMotionEpochRef.current
    stageCalendarTransition(motion)
    setCalendarMotion(motion)
    window.clearTimeout(calendarMotionTimerRef.current)
    calendarMotionTimerRef.current = window.setTimeout(() => {
      if (epoch !== calendarMotionEpochRef.current) return
      if (activePageRef.current !== 'calendar') {
        commitPendingCalendarIntent()
        return
      }
      calendarMotionTimerRef.current = null
      setCalendarMotion('')
      calendarOutgoingSurfaceRef.current?.remove()
      calendarOutgoingSurfaceRef.current = null
      const pending = calendarPendingTransitionRef.current
      calendarPendingTransitionRef.current = null
      if (pending) transitionCalendar(pending.date, pending.view)
    }, compactCalendarLayout ? 300 : 220)
  }

  function transitionCalendar(targetDate, targetView = calendarViewRef.current) {
    const currentView = calendarViewRef.current
    const transition = calendarTransition(
      calendarDateRef.current,
      currentView,
      targetDate,
      targetView,
    )
    setCalendarPopover(null)
    if (calendarMotionTimerRef.current !== null
      && !window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      calendarPendingTransitionRef.current = transition.date !== calendarDateRef.current
        || transition.view !== currentView
        ? { date: transition.date, view: transition.view }
        : null
      return
    }
    calendarPendingTransitionRef.current = null
    if (transition.motion) startCalendarMotion(transition.motion)
    commitCalendarTarget(transition.date, transition.view)
  }

  function moveCalendar(direction) {
    const target = queuedCalendarPage(
      calendarDateRef.current,
      calendarViewRef.current,
      calendarPendingTransitionRef.current,
      direction,
    )
    transitionCalendar(target.date, target.view)
  }

  function beginCalendarSwipe(event) {
    if (calendarView === 'year' || event.touches.length !== 1) return
    const touch = event.touches[0]
    calendarGestureRef.current = {
      x: touch.clientX,
      y: touch.clientY,
      axis: null,
      view: calendarView,
      monthExpanded,
      scrollTop: pageContentRef.current?.scrollTop || 0,
      scrollLocked: false,
      blocked: Boolean(event.target.closest('input, select, textarea, a, .time-all-day-overflow, .time-deadline-marker, .time-deadline-badge')),
    }
  }

  // Pointer-based swipe for the day/week calendar: lets Windows/macOS mouse
  // users drag horizontally to page the calendar, matching the touch gesture.
  function beginCalendarPointerSwipe(event) {
    if (calendarView === 'year' || event.isPrimary === false) return
    if (event.pointerType === 'mouse' && event.button !== 0) return
    if (event.target.closest('input, select, textarea, a')) return
    if (event.target.closest('.time-all-day-overflow')) return
    if (event.target.closest('.time-course-block')) return
    if (event.target.closest('.time-deadline-marker, .time-deadline-badge')) return

    calendarGestureRef.current = {
      x: event.clientX,
      y: event.clientY,
      axis: null,
      view: calendarView,
      monthExpanded,
      scrollTop: pageContentRef.current?.scrollTop || 0,
      scrollLocked: false,
      blocked: false,
      pointerId: event.pointerId,
      pointerTarget: event.currentTarget,
      pointerCaptured: false,
    }
  }

  function updateCalendarPointerSwipe(event) {
    const start = calendarGestureRef.current
    if (!start || start.view === 'month' || start.pointerId !== event.pointerId) return
    const deltaX = event.clientX - start.x
    const deltaY = event.clientY - start.y
    if (!start.axis && Math.max(Math.abs(deltaX), Math.abs(deltaY)) >= 8) {
      if (Math.abs(deltaX) > Math.abs(deltaY) * 1.12) start.axis = 'horizontal'
      else if (Math.abs(deltaY) > Math.abs(deltaX) * 1.12) start.axis = 'vertical'
    }

    if (start.axis === 'horizontal') {
      if (!start.pointerCaptured) {
        try {
          start.pointerTarget.setPointerCapture(event.pointerId)
          start.pointerCaptured = true
        } catch {
          // Pointer capture is optional in older embedded WebViews.
        }
      }
      lockCalendarVerticalScroll(start)
      event.preventDefault()
    }
  }

  function finishCalendarPointerSwipe(event) {
    const start = calendarGestureRef.current
    if (!start || start.view === 'month' || start.pointerId !== event.pointerId) return
    calendarGestureRef.current = null
    unlockCalendarVerticalScroll(start)
    if (start.pointerCaptured) {
      try {
        start.pointerTarget.releasePointerCapture(event.pointerId)
      } catch {
        // The browser may release capture before pointerup.
      }
    }

    if (start.axis !== 'horizontal') return
    const deltaX = event.clientX - start.x
    const deltaY = event.clientY - start.y
    const direction = calendarSwipeDirection(deltaX, deltaY)
    if (!direction) return
    suppressCalendarClickUntilRef.current = Date.now() + 400
    moveCalendar(direction)
  }

  function cancelCalendarPointerSwipe(event) {
    const start = calendarGestureRef.current
    if (!start || start.view === 'month' || start.pointerId !== event.pointerId) return
    calendarGestureRef.current = null
    unlockCalendarVerticalScroll(start)
  }

  function lockCalendarVerticalScroll(start) {
    if (!start || start.scrollLocked) return
    start.scrollLocked = true
    pageContentRef.current?.classList.add('calendar-gesture-locked')
  }

  function unlockCalendarVerticalScroll(start) {
    if (!start?.scrollLocked) return
    pageContentRef.current?.classList.remove('calendar-gesture-locked')
    start.scrollLocked = false
  }

  function monthLength(styles, property, fallback) {
    const value = Number.parseFloat(styles.getPropertyValue(property))
    return Number.isFinite(value) && value > 0 ? value : fallback
  }

  function monthDragGeometry(surface) {
    const calendar = surface.querySelector('.month-calendar')
    if (!calendar) return null
    const styles = window.getComputedStyle(surface)
    const collapsedHeight = monthLength(styles, '--month-collapsed-height', 440)
    const expandedHeight = Math.max(
      collapsedHeight,
      monthLength(styles, '--month-expanded-height', 776) - 28,
    )
    const collapsedRowHeight = monthLength(styles, '--month-collapsed-row-height', 62)
    const expandedRowHeight = Math.max(
      collapsedRowHeight,
      monthLength(styles, '--month-expanded-row-height', 118),
    )
    const travelDistance = Math.max(1, expandedHeight - collapsedHeight)
    const currentHeight = calendar.getBoundingClientRect().height
    const currentProgress = Math.max(
      0,
      Math.min(1, (currentHeight - collapsedHeight) / travelDistance),
    )
    return {
      surface,
      calendar,
      collapsedHeight,
      expandedHeight,
      collapsedRowHeight,
      expandedRowHeight,
      travelDistance,
      currentProgress,
    }
  }

  function applyMonthDragVisual(geometry, progress) {
    const normalized = Math.max(0, Math.min(1, progress))
    const height = geometry.collapsedHeight
      + (geometry.expandedHeight - geometry.collapsedHeight) * normalized
    const rowHeight = geometry.collapsedRowHeight
      + (geometry.expandedRowHeight - geometry.collapsedRowHeight) * normalized
    const { surface, calendar } = geometry
    surface.classList.remove('month-settling')
    surface.classList.add('month-dragging')
    calendar.style.height = `${height}px`
    surface.style.setProperty('--month-live-row-height', `${rowHeight}px`)
    surface.style.setProperty('--month-drag-progress', String(normalized))
    surface.style.setProperty('--month-handle-left-angle', `${-24 * normalized}deg`)
    surface.style.setProperty('--month-handle-right-angle', `${24 * normalized}deg`)
    surface.style.setProperty('--month-handle-offset-y', `${2 * normalized}px`)
  }

  function clearMonthDragVisual(surface) {
    if (!surface) return
    surface.classList.remove('month-dragging', 'month-settling')
    const calendar = surface.querySelector('.month-calendar')
    calendar?.style.removeProperty('height')
    surface.style.removeProperty('--month-live-row-height')
    surface.style.removeProperty('--month-drag-progress')
    surface.style.removeProperty('--month-handle-left-angle')
    surface.style.removeProperty('--month-handle-right-angle')
    surface.style.removeProperty('--month-handle-offset-y')
  }

  function cancelMonthSettle() {
    window.clearTimeout(monthExpansionTimerRef.current)
    monthExpansionTimerRef.current = null
    window.cancelAnimationFrame(monthExpansionFrameRef.current)
    monthExpansionFrameRef.current = 0
    monthExpansionEpochRef.current += 1
  }

  function settleMonthDrag(geometry, progress, expanded) {
    const normalized = Math.max(0, Math.min(1, progress))
    const targetProgress = expanded ? 1 : 0
    const currentHeight = geometry.collapsedHeight
      + (geometry.expandedHeight - geometry.collapsedHeight) * normalized
    const targetHeight = expanded ? geometry.expandedHeight : geometry.collapsedHeight
    const currentRowHeight = geometry.collapsedRowHeight
      + (geometry.expandedRowHeight - geometry.collapsedRowHeight) * normalized
    const targetRowHeight = expanded
      ? geometry.expandedRowHeight
      : geometry.collapsedRowHeight
    const { surface, calendar } = geometry

    cancelMonthSettle()
    const epoch = monthExpansionEpochRef.current
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      setMonthExpanded(expanded)
      clearMonthDragVisual(surface)
      return
    }
    surface.classList.remove('month-dragging')
    surface.classList.add('month-settling')
    calendar.style.height = `${currentHeight}px`
    surface.style.setProperty('--month-live-row-height', `${currentRowHeight}px`)
    surface.style.setProperty('--month-drag-progress', String(normalized))
    surface.style.setProperty('--month-handle-left-angle', `${-24 * normalized}deg`)
    surface.style.setProperty('--month-handle-right-angle', `${24 * normalized}deg`)
    surface.style.setProperty('--month-handle-offset-y', `${2 * normalized}px`)
    void calendar.offsetHeight
    setMonthExpanded(expanded)

    monthExpansionFrameRef.current = window.requestAnimationFrame(() => {
      monthExpansionFrameRef.current = 0
      if (!surface.isConnected || epoch !== monthExpansionEpochRef.current) return
      calendar.style.height = `${targetHeight}px`
      surface.style.setProperty('--month-live-row-height', `${targetRowHeight}px`)
      surface.style.setProperty('--month-drag-progress', String(targetProgress))
      surface.style.setProperty('--month-handle-left-angle', `${-24 * targetProgress}deg`)
      surface.style.setProperty('--month-handle-right-angle', `${24 * targetProgress}deg`)
      surface.style.setProperty('--month-handle-offset-y', `${2 * targetProgress}px`)
      monthExpansionTimerRef.current = window.setTimeout(() => {
        monthExpansionTimerRef.current = null
        if (epoch === monthExpansionEpochRef.current) clearMonthDragVisual(surface)
      }, 300)
    })
  }

  function changeMonthExpansion(expanded) {
    const surface = calendarAnimatedSurfaceRef.current
    if (!surface) {
      setMonthExpanded(expanded)
      return
    }
    const geometry = monthDragGeometry(surface)
    if (!geometry) {
      setMonthExpanded(expanded)
      return
    }
    settleMonthDrag(geometry, geometry.currentProgress, expanded)
  }

  function beginMonthPointerSwipe(event) {
    if (!compactCalendarLayout || calendarView !== 'month' || event.isPrimary === false) return
    if (event.pointerType === 'mouse' && event.button !== 0) return
    const target = event.target instanceof Element ? event.target : null
    if (target?.closest('input, select, textarea, a, .month-entry-overflow')) return
    if (target?.closest('.month-expansion-handle, .month-expansion-accessibility-action')) return

    const surface = event.currentTarget
    cancelMonthSettle()
    const geometry = monthDragGeometry(surface)
    if (!geometry) return
    calendarGestureRef.current = {
      x: event.clientX,
      y: event.clientY,
      axis: null,
      view: 'month',
      monthExpanded,
      geometry,
      progress: geometry.currentProgress,
      velocityY: 0,
      lastY: event.clientY,
      lastTime: event.timeStamp,
      scrollLocked: false,
      pointerId: event.pointerId,
      pointerTarget: surface,
    }
  }

  function updateMonthPointerSwipe(event) {
    const start = calendarGestureRef.current
    if (!start || start.view !== 'month' || start.pointerId !== event.pointerId) return
    const deltaX = event.clientX - start.x
    const deltaY = event.clientY - start.y
    if (!start.axis && Math.max(Math.abs(deltaX), Math.abs(deltaY)) >= 8) {
      if (Math.abs(deltaX) > Math.abs(deltaY) * 1.12) start.axis = 'horizontal'
      else if (Math.abs(deltaY) > Math.abs(deltaX) * 1.12) start.axis = 'vertical'
    }

    // Capture only a committed swipe. Capturing on pointerdown steals
    // taps and long presses from the date and event buttons inside a cell.
    if (start.axis && !start.captured) {
      start.captured = true
      try { start.pointerTarget.setPointerCapture(event.pointerId) } catch { /* optional on older WebViews */ }
    }
    if (start.axis === 'horizontal') {
      lockCalendarVerticalScroll(start)
      event.preventDefault()
      return
    }
    if (start.axis !== 'vertical') return

    const elapsed = event.timeStamp - start.lastTime
    if (elapsed > 0) start.velocityY = (event.clientY - start.lastY) / elapsed
    start.lastY = event.clientY
    start.lastTime = event.timeStamp
    start.progress = calendarMonthDragProgress(
      start.geometry.currentProgress,
      deltaY,
      start.geometry.travelDistance,
    )
    applyMonthDragVisual(start.geometry, start.progress)
    lockCalendarVerticalScroll(start)
    event.preventDefault()
  }

  function finishMonthPointerSwipe(event) {
    const start = calendarGestureRef.current
    if (!start || start.view !== 'month' || start.pointerId !== event.pointerId) return
    calendarGestureRef.current = null
    unlockCalendarVerticalScroll(start)
    try {
      start.pointerTarget.releasePointerCapture(event.pointerId)
    } catch {
      // The browser may release capture before pointerup.
    }

    const deltaX = event.clientX - start.x
    const deltaY = event.clientY - start.y
    if (start.axis === 'horizontal') {
      clearMonthDragVisual(start.geometry.surface)
      const direction = calendarSwipeDirection(deltaX, deltaY)
      if (!direction) return
      suppressCalendarClickUntilRef.current = Date.now() + 400
      moveCalendar(direction)
      return
    }
    if (start.axis !== 'vertical') {
      clearMonthDragVisual(start.geometry.surface)
      return
    }

    const releaseVelocity = event.timeStamp - start.lastTime > 80 ? 0 : start.velocityY
    const expanded = calendarMonthExpansionTarget(start.progress, releaseVelocity)
    suppressCalendarClickUntilRef.current = Date.now() + 400
    settleMonthDrag(start.geometry, start.progress, expanded)
  }

  function cancelMonthPointerSwipe(event) {
    const start = calendarGestureRef.current
    if (!start || start.view !== 'month' || start.pointerId !== event.pointerId) return
    calendarGestureRef.current = null
    unlockCalendarVerticalScroll(start)
    settleMonthDrag(start.geometry, start.progress, start.monthExpanded)
  }

  function updateCalendarSwipe(event) {
    const start = calendarGestureRef.current
    if (!start || start.blocked || event.touches.length !== 1) return
    const touch = event.touches[0]
    const deltaX = touch.clientX - start.x
    const deltaY = touch.clientY - start.y
    if (!start.axis && Math.max(Math.abs(deltaX), Math.abs(deltaY)) >= 10) {
      if (Math.abs(deltaX) > Math.abs(deltaY) * 1.12) start.axis = 'horizontal'
      else if (Math.abs(deltaY) > Math.abs(deltaX) * 1.12) start.axis = 'vertical'
    }
    if (start.axis === 'horizontal') {
      lockCalendarVerticalScroll(start)
      if (event.cancelable) event.preventDefault()
    }
    if (start.axis === 'vertical' && start.view === 'month') {
      const expanded = calendarMonthExpansion(deltaX, deltaY)
      const canToggle = expanded !== null
        && expanded !== start.monthExpanded
        && (!expanded || start.scrollTop <= 1)
      if (canToggle) {
        lockCalendarVerticalScroll(start)
        if (event.cancelable) event.preventDefault()
      }
    }
  }

  function finishCalendarSwipe(event) {
    const start = calendarGestureRef.current
    calendarGestureRef.current = null
    unlockCalendarVerticalScroll(start)
    if (!start || start.blocked || event.changedTouches.length !== 1) return
    const touch = event.changedTouches[0]
    const deltaX = touch.clientX - start.x
    const deltaY = touch.clientY - start.y
    const direction = calendarSwipeDirection(deltaX, deltaY)
    if (!direction && calendarView === 'month') {
      const expanded = calendarMonthExpansion(deltaX, deltaY)
      if (expanded === null || expanded === monthExpanded) return
      if (expanded && start.scrollTop > 1) return
      suppressCalendarClickUntilRef.current = Date.now() + 400
      setMonthExpanded(expanded)
      return
    }
    if (!direction) return
    suppressCalendarClickUntilRef.current = Date.now() + 400
    moveCalendar(direction)
  }

  function cancelCalendarSwipe() {
    unlockCalendarVerticalScroll(calendarGestureRef.current)
    calendarGestureRef.current = null
  }

  function handleMonthCalendarKeyDown(event) {
    if (!compactCalendarLayout || calendarView !== 'month') return
    // Left/right move the selected date by one day (Windows keyboard
    // navigation). Up/down keep their collapse/expand meaning and move by
    // a week when the month is already expanded.
    const horizontalOffset = {
      ArrowLeft: -1,
      ArrowRight: 1,
    }[event.key]
    if (horizontalOffset !== undefined) {
      event.preventDefault()
      suppressCalendarClickUntilRef.current = Date.now() + 400
      transitionCalendar(addDays(calendarDateRef.current, horizontalOffset), calendarView)
      return
    }
    const wantsExpanded = event.key === 'ArrowDown' ? true : event.key === 'ArrowUp' ? false : null
    if (wantsExpanded === null) return
    event.preventDefault()
    if (wantsExpanded === monthExpanded) {
      // Already in the target state: move by a week instead.
      const weekOffset = wantsExpanded ? 7 : -7
      suppressCalendarClickUntilRef.current = Date.now() + 400
      transitionCalendar(addDays(calendarDateRef.current, weekOffset), calendarView)
      return
    }
    changeMonthExpansion(wantsExpanded)
  }

  function jumpFromYearPopover(view) {
    const date = calendarPopover?.date
    if (!date) return
    transitionCalendar(date, view)
  }

  function chooseCalendarView(view) {
    if (view === calendarViewRef.current) return
    transitionCalendar(calendarDateRef.current, view)
  }

  function openYearDayPopover(event, dateString) {
    const popoverWidth = 300
    const popoverHeight = 440
    const x = Math.min(event.clientX + 12, window.innerWidth - popoverWidth - 12)
    const y = Math.min(event.clientY + 12, window.innerHeight - popoverHeight - 12)
    transitionCalendar(dateString, 'year')
    setCalendarPopover({
      date: dateString,
      x: Math.max(12, x),
      y: Math.max(12, y),
    })
  }

  function selectYearDate(event, dateString) {
    // A double-click fires two click events first; defer the single-click
    // action so the desktop double-click (open month view) wins cleanly.
    if (!compactCalendarLayout) {
      const point = { clientX: event.clientX, clientY: event.clientY }
      window.clearTimeout(yearClickTimerRef.current)
      yearClickTimerRef.current = window.setTimeout(() => {
        openYearDayPopover(point, dateString)
      }, 250)
      return
    }
    openYearDayPopover(event, dateString)
  }

  function openDesktopYearMonth(event, dateString) {
    if (compactCalendarLayout) return
    event.preventDefault()
    window.clearTimeout(yearClickTimerRef.current)
    transitionCalendar(dateString, 'month')
  }

  async function runTask(name, task) {
    setLoadingTasks((current) => [...current, name])
    setError('')
    try {
      await task()
    } catch (taskError) {
      setError(taskError.message)
    } finally {
      setLoadingTasks((current) => current.filter((item) => item !== name))
    }
  }

  async function loadSchedule() {
    if (settingsSaving || !settingsLoaded || courseEditBusyRef.current) return false
    if (!settings.automaticTermDetectionEnabled) {
      const validationError = manualTermValidationError(settings.termId, settings.termStartDate)
      if (validationError) {
        setError(validationError)
        return false
      }
    }
    let succeeded = false
    await runTask('schedule', async () => {
      const accountDataRevision = localDataClearRevision.current
      const courseEditRevision = courseEditRevisionRef.current
      const requestTerm = scheduleRequestTerm(settings)
      const data = await command('fetch_schedule', requestBody(settings, {
        term_id: requestTerm.termId,
        term_start_date: requestTerm.termStartDate,
        automatic_term_detection_enabled: settings.automaticTermDetectionEnabled,
      }))
      if (accountDataRevision !== localDataClearRevision.current) return
      if (courseEditRevision !== courseEditRevisionRef.current) return
      setSchedule(data)
      setCalendarImportedPath('')
      setTodayPersonalSchedule(true)
      // Auto-apply the authoritative term info returned by the backend so
      // users never need to hand-enter the semester id or start date.
      const scheduleSettings = settingsWithScheduleTerm(settings, data)
      if (scheduleSettings !== settings) {
        const termChanged = settings.termId !== scheduleSettings.termId
          || settings.termStartDate !== scheduleSettings.termStartDate
        if (termChanged) {
          // Keep persistence outside the React state updater. Updaters may run
          // more than once in development, while saving credentials/settings
          // must remain a single, observable operation.
          const persisted = await command('save_saved_settings', {
            ...settingsToPayload(scheduleSettings),
            teaching_cloud_password: null,
            clear_teaching_cloud_password: false,
          })
          if (accountDataRevision !== localDataClearRevision.current) return
          if (courseEditRevision !== courseEditRevisionRef.current) return
          const persistedSettings = savedSettingsToState(persisted, scheduleSettings)
          const persistedCredential = savedCredentialSnapshot(persistedSettings)
          savedCredentialState.current = persistedCredential
          if (scheduleSettings.password) {
            resetAssignmentCredentialCache()
          }
          setSettings((current) => ({
            ...current,
            termId: persistedSettings.termId,
            termStartDate: persistedSettings.termStartDate,
            hasSavedPassword: accountHasSavedPassword(current.account, persistedCredential),
            hasSavedTeachingCloudPassword: current.account.trim() === persistedCredential.account
              && persistedCredential.hasSavedTeachingCloudPassword,
          }))
        }
      }
      const nextState = getWeekState(data.courses, data.term_start_date, todayDate)
      const nextFreeSlots = slotMeta.map((slot) => slot.index).filter((slot) => !nextState.busySlots.includes(slot))
      setTodaySlots(nextFreeSlots)
      succeeded = true
    })
    return succeeded
  }

  async function loadWeather(campusId = queryCampusId) {
    const revision = weatherRevisionRef.current + 1
    weatherRevisionRef.current = revision
    setWeatherLoading(true)
    setWeatherError('')
    try {
      const key = campusId + ':' + todayDate
      if (weatherRequestRef.current?.key !== key) {
        const pending = command('fetch_weather', { campus_id: campusId })
        weatherRequestRef.current = {key, pending}
      }
      const data = await weatherRequestRef.current.pending
      if (revision !== weatherRevisionRef.current) return
      if (!matchesCampusWeather(data, campusId, todayDate)) throw new Error('天气获取失败')
      setWeather(data)
    } catch (weatherFetchError) {
      if (revision !== weatherRevisionRef.current) return
      setWeather(null)
      setWeatherError(weatherFetchError.message)
    } finally {
      if (revision === weatherRevisionRef.current) {
        weatherRequestRef.current = null
        setWeatherLoading(false)
      }
    }
  }

  async function loadAlmanac(date = calendarDate, force = false) {
    if (!force && almanacByDateRef.current[date]) return
    const revision = almanacRevisionRef.current + 1
    almanacRevisionRef.current = revision
    setAlmanacLoadingDate(date)
    setAlmanacErrorByDate((current) => ({ ...current, [date]: '' }))
    try {
      const data = await command('fetch_almanac', { date })
      if (revision !== almanacRevisionRef.current) return
      setAlmanacByDate((current) => ({ ...current, [date]: data }))
    } catch (almanacFetchError) {
      if (revision !== almanacRevisionRef.current) return
      setAlmanacErrorByDate((current) => ({ ...current, [date]: almanacFetchError.message }))
    } finally {
      if (revision === almanacRevisionRef.current) setAlmanacLoadingDate('')
    }
  }

  async function loadDeadlines(date = calendarDate, force = false) {
    if (!force && deadlinesByDate[date]) return
    const revision = deadlinesRevisionRef.current + 1
    deadlinesRevisionRef.current = revision
    setDeadlinesLoadingDate(date)
    setDeadlinesErrorByDate((current) => ({ ...current, [date]: '' }))
    try {
      const data = await command('fetch_deadlines', { date })
      if (revision !== deadlinesRevisionRef.current) return
      setDeadlinesByDate((current) => ({ ...current, [date]: data }))
    } catch (deadlineError) {
      if (revision !== deadlinesRevisionRef.current) return
      setDeadlinesErrorByDate((current) => ({ ...current, [date]: deadlineError.message }))
    } finally {
      if (revision === deadlinesRevisionRef.current) setDeadlinesLoadingDate('')
    }
  }

  function applyDeadlineCalendarResponse(startDate, endDate, data) {
    const rangeDates = datesInRange(startDate, endDate)
    const itemsByDate = new Map()
    ;(data?.items || []).forEach((item) => {
      const date = datePart(item.primary_deadline)
      if (!itemsByDate.has(date)) itemsByDate.set(date, [])
      itemsByDate.get(date).push(item)
    })
    rangeDates.forEach((date) => deadlineCoveredDatesRef.current.add(date))
    setDeadlinesByDate((current) => {
      const next = { ...current }
      rangeDates.forEach((date) => {
        next[date] = {
          date,
          fetched_at: data.fetched_at,
          source: data.source,
          used_backup: data.used_backup,
          items: itemsByDate.get(date) || [],
        }
      })
      return next
    })
    setDeadlinesErrorByDate((current) => {
      const next = { ...current }
      rangeDates.forEach((date) => { next[date] = '' })
      return next
    })
  }

  function invalidateCalendarSupplementRange(startDate, endDate) {
    const rangeSuffix = `:${startDate}:${endDate}`
    requestedCalendarSupplementRanges.current = new Set(
      [...requestedCalendarSupplementRanges.current].filter((key) => (
        !String(key).endsWith(rangeSuffix)
        || String(key).startsWith('deadlines:')
      )),
    )
  }

  function scheduleDeadlinePreheat(plan, delay) {
    window.clearTimeout(deadlinePreheatTimerRef.current)
    if (!deadlinePreheatEnabledRef.current) return
    deadlinePreheatTimerRef.current = window.setTimeout(() => {
      void preheatDeadlineCalendar(plan)
    }, delay)
  }

  async function preheatDeadlineCalendar(plan) {
    if (!deadlinePreheatEnabledRef.current) return false
    if (deadlinePreheatPromiseRef.current) return deadlinePreheatPromiseRef.current
    const { startDate, endDate } = plan
    const request = command('fetch_deadline_calendar', {
      start_date: startDate,
      end_date: endDate,
    }).then((data) => {
      applyDeadlineCalendarResponse(startDate, endDate, data)
      scheduleDeadlinePreheat(plan, DEADLINE_SOURCE_REFRESH_MS)
      return true
    }).catch(() => {
      scheduleDeadlinePreheat(plan, DEADLINE_PREFETCH_RETRY_MS)
      return false
    }).finally(() => {
      if (deadlinePreheatPromiseRef.current === request) deadlinePreheatPromiseRef.current = null
    })
    deadlinePreheatPromiseRef.current = request
    return request
  }

  async function loadAssignments(date = calendarDate, force = false) {
    if (!force && assignmentsByDate[date]) return
    const revision = assignmentsRevisionRef.current + 1
    assignmentsRevisionRef.current = revision
    setAssignmentsLoadingDate(date)
    setAssignmentsErrorByDate((current) => ({ ...current, [date]: '' }))
    try {
      const data = await courseDataOwner.current.assignmentsForDates(date,date,{force})
      if (revision !== assignmentsRevisionRef.current) return
      setAssignmentsByDate((current) => ({ ...current, [date]: data }))
    } catch (assignmentError) {
      if (revision !== assignmentsRevisionRef.current) return
      setAssignmentsErrorByDate((current) => ({ ...current, [date]: assignmentError.message }))
    } finally {
      if (revision === assignmentsRevisionRef.current) setAssignmentsLoadingDate('')
    }
  }

  async function loadCalendarSupplements(
    startDate,
    endDate,
    includeDeadlines,
    forceCustom = false,
  ) {
    const rangeDates = datesInRange(startDate, endDate)
    if (!rangeDates.length) return
    const accountDataRevision = localDataClearRevision.current
    const assignmentCredentialRevision = assignmentCredentialRevisionRef.current
    const accountScopeKey = savedCredentialState.current.account || settings.account.trim() || 'anonymous'
    const assignmentKey = `assignments:${accountScopeKey}:${startDate}:${endDate}`
    const deadlineKey = `deadlines:${startDate}:${endDate}`
    const customURL = String(settings.customDeadlinesUrl || '').trim()
    const customDeadlineKey = `custom-deadlines:${customURL}:${startDate}:${endDate}`
    const selectedDate = calendarDateRef.current
    const selectedDateInRange = selectedDate >= startDate && selectedDate <= endDate
    const tasks = []

    if (!requestedCalendarSupplementRanges.current.has(assignmentKey)) {
      requestedCalendarSupplementRanges.current.add(assignmentKey)
      if (selectedDateInRange) setAssignmentsLoadingDate(selectedDate)
      tasks.push(courseDataOwner.current.assignmentsForDates(startDate,endDate).then((data) => {
        if (accountDataRevision !== localDataClearRevision.current || assignmentCredentialRevision !== assignmentCredentialRevisionRef.current) return
        const itemsByDate = new Map()
        ;(data?.items || []).forEach((item) => {
          const date = assignmentDay(item.deadline)
          if (!date) return
          if (!itemsByDate.has(date)) itemsByDate.set(date, [])
          itemsByDate.get(date).push(item)
        })
        setAssignmentsByDate((current) => {
          const next = { ...current }
          rangeDates.forEach((date) => {
            next[date] = {
              date,
              source: data.source,
              items: itemsByDate.get(date) || [],
              unavailable_reason: null,
            }
          })
          return next
        })
        setAssignmentsErrorByDate((current) => {
          const next = { ...current }
          rangeDates.forEach((date) => { next[date] = '' })
          return next
        })
      }).catch((assignmentError) => {
        if (assignmentCredentialRevision !== assignmentCredentialRevisionRef.current) return
        requestedCalendarSupplementRanges.current.delete(assignmentKey)
        if (accountDataRevision !== localDataClearRevision.current) return
        setAssignmentsErrorByDate((current) => {
          const next = { ...current }
          rangeDates.forEach((date) => { next[date] = assignmentError.message })
          return next
        })
      }).finally(() => {
        if (selectedDateInRange && assignmentCredentialRevision === assignmentCredentialRevisionRef.current) setAssignmentsLoadingDate('')
      }))
    }

    const deadlineRangeCovered = rangeDates.every((date) => deadlineCoveredDatesRef.current.has(date))
    if (includeDeadlines && !deadlineRangeCovered && !requestedCalendarSupplementRanges.current.has(deadlineKey)) {
      requestedCalendarSupplementRanges.current.add(deadlineKey)
      if (selectedDateInRange) setDeadlinesLoadingDate(selectedDate)
      tasks.push((async () => {
        try {
          const preheat = deadlinePreheatPromiseRef.current
          if (preheat) {
            // Reuse the startup request when it succeeds. If it fails, fall
            // through to the visible range request so a silent background
            // preheat can never suppress the user's calendar data or error.
            await preheat
          }
          if (rangeDates.every((date) => deadlineCoveredDatesRef.current.has(date))) return
          const data = await command('fetch_deadline_calendar', {
            start_date: startDate,
            end_date: endDate,
          })
          applyDeadlineCalendarResponse(startDate, endDate, data)
        } catch (deadlineError) {
          requestedCalendarSupplementRanges.current.delete(deadlineKey)
          setDeadlinesErrorByDate((current) => {
            const next = { ...current }
            rangeDates.forEach((date) => { next[date] = deadlineError.message })
            return next
          })
        } finally {
          if (selectedDateInRange) setDeadlinesLoadingDate('')
        }
      })())
    }

    if (forceCustom) requestedCalendarSupplementRanges.current.delete(customDeadlineKey)
    if (settings.customDeadlinesEnabled && customURL
      && !requestedCalendarSupplementRanges.current.has(customDeadlineKey)) {
      requestedCalendarSupplementRanges.current.add(customDeadlineKey)
      if (selectedDateInRange) setCustomDeadlinesLoadingDate(selectedDate)
      tasks.push(command('fetch_custom_deadline_calendar', {
        url: customURL,
        start_date: startDate,
        end_date: endDate,
      }).then((data) => {
        const itemsByDate = new Map()
        ;(data?.items || []).forEach((item) => {
          const date = datePart(item.primary_deadline)
          if (!itemsByDate.has(date)) itemsByDate.set(date, [])
          itemsByDate.get(date).push(item)
        })
        setCustomDeadlinesByDate((current) => {
          const next = { ...current }
          rangeDates.forEach((date) => {
            next[date] = {
              date,
              source: data.source || customURL,
              items: itemsByDate.get(date) || [],
            }
          })
          return next
        })
        setCustomDeadlinesErrorByDate((current) => {
          const next = { ...current }
          rangeDates.forEach((date) => { next[date] = '' })
          return next
        })
      }).catch((customError) => {
        requestedCalendarSupplementRanges.current.delete(customDeadlineKey)
        setCustomDeadlinesErrorByDate((current) => {
          const next = { ...current }
          rangeDates.forEach((date) => { next[date] = customError.message })
          return next
        })
      }).finally(() => {
        if (selectedDateInRange) setCustomDeadlinesLoadingDate('')
      }))
    }

    await Promise.allSettled(tasks)
  }

  async function importSystemCalendar() {
    if (settingsSaving) return
    await runTask('calendar-import', async () => {
      const path = await command('import_schedule_to_calendar')
      setCalendarImportedPath(path)
    })
  }

  async function importFavoriteDeadlines() {
    if (settingsSaving || !favoriteDeadlines.length) return
    await runTask('favorite-calendar-import', async () => {
      const path = await command('import_favorite_deadlines_to_calendar', {
        items: normalizeFavoriteDeadlines(favoriteDeadlines),
      })
      setCalendarImportedPath(path)
    })
  }

  async function clearAllLocalData() {
    languageTransition.cancel()
    courseDataOwner.current.clear()
    let desktopUpdateDataCleared = false
    if (desktopUpdatesSupported) desktopUpdates.pause()
    setDesktopReleaseLinkError(null)
    clearingDataRef.current = true
    holidayLoader.clear()
    await runTask('clear-local-data', async () => {
      todayAvailability.reset()
      const previousSavedCredential = { ...savedCredentialState.current }
      credentialStateRevision.current += 1
      localDataClearRevision.current += 1
      qmplusFeatureRevision.current += 1
      setSettings(current => ({ ...current, qmplusEnabled: false }))
      autoFetchedScheduleKey.current = ''
      savedCredentialState.current = { account: '', hasSavedPassword: false }
      let restartRequired = false
      try {
        await qmplusFeatureWork.current?.catch(() => {})
        const result = await command('clear_local_data')
        if (result !== true && result?.cleared !== true) throw new Error(t('清除本地数据失败。'))
        setHolidayDataByYear(bundledHolidayYears())
        desktopUpdateDataCleared = true
        restartRequired = result?.restart_required === true
      } catch (clearError) {
        if (!clearError.accountScopeCleared) {
          savedCredentialState.current = previousSavedCredential
        } else {
          // Cleanup may fail after the native account has already been revoked.
          clearAccountScopedViewState()
          setSettings(current => ({...current, account:'', password:'', teachingCloudPassword:'',
            hasSavedPassword:false, hasSavedTeachingCloudPassword:false, clearTeachingCloudPassword:false}))
        }
        throw clearError
      }
      setSettings({
        ...startupSettingsToState({}, metadata),
      })
      setQueryCampusId(metadata.campuses?.[0]?.id || DEFAULT_SETTINGS.campusId)
      clearAccountScopedViewState()
      try {
        window.localStorage.removeItem(FAVORITE_DEADLINES_STORAGE_KEY)
      } catch {
        // The backend clear already succeeded; storage may be unavailable in
        // hardened/private WebViews, so keep the in-memory reset authoritative.
      }
      setFavoriteDeadlines([])
      setActivityEditor(null)
      setSavedActivity(null)
      try {
        await clearActivities()
        setActivityLibrary({records:[]})
      } catch {
        setError(t('活动删除失败'))
      }
      setSharingOpen(false)
      setSharedDetail(null)
      setSharedLibrary({records:[]})
      try { writeShared([]) } catch { setError(uiLanguage==='zh-Hans' ? '未能清除好友课表，请重试。' : 'Could not clear shared schedules. Try again.') }
      try {
        colorTheme.clear()
      } catch {
        // Keep a storage failure visible; do not silently claim theme deletion.
        setError(t('无法清除本地主题设置，请重试。'))
      }
      setCustomDeadlinesByDate({})
      setCustomDeadlinesErrorByDate({})
      setCustomDeadlinesLoadingDate('')
      setMinSeats(0)
      setSettingsSaved(false)
      setClearConfirmationOpen(false)
      if (restartRequired) setError(current => [current, t('QMplus 网页会话需要清理，请重新启动应用。')].filter(Boolean).join(' '))
    }).finally(() => {
      clearingDataRef.current = false
      if (desktopUpdatesSupported) desktopUpdates.resume({ clear: desktopUpdateDataCleared })
    })
  }

  function clearAccountScopedViewState() {
    courseEditRevisionRef.current += 1
    courseEditBusyRef.current = false
    setCourseEditBusy(false)
    setCourseEditError('')
    assignmentCredentialRevisionRef.current += 1
    setCourseDeletions([])
    setCourseEditDialog(null)
    setCourseRecoveryOpen(false)
    setReminderSettingsStatus('')
    assignmentsRevisionRef.current += 1
    requestedCalendarSupplementRanges.current.clear()
    setCalendarSupplementRevision((current) => current + 1)
    setSchedule(null)
    todayAvailability.reset()
    setAssignmentsByDate({})
    setCalendarAssignmentDetail(null)
    setCalendarDeadlineGroup(null)
    setAssignmentsErrorByDate({})
    setAssignmentsLoadingDate('')
    setTodaySlots([])
    setForecastSlots(null)
    setRoomDateChoice('')
    setSkipPast(false)
    clearBuildingSelections()
    setTodayPersonalSchedule(true)
    setForecastPersonalSchedule(true)
    setCalendarImportedPath('')
  }

  function resetAssignmentCredentialCache() {
    courseDataOwner.current.resetCloud()
    assignmentsRevisionRef.current += 1
    assignmentCredentialRevisionRef.current += 1
    requestedCalendarSupplementRanges.current.clear()
    setAssignmentsByDate({})
    setCalendarAssignmentDetail(null)
    setCalendarDeadlineGroup(null)
    setAssignmentsErrorByDate({})
    setAssignmentsLoadingDate('')
    setCalendarSupplementRevision((value) => value + 1)
  }

  function courseAccount() {
    return savedCredentialState.current.account || (hasTauriRuntime() ? '' : 'browser-preview')
  }

  function openCourseDetails(course, date) {
    if (course?.sharedOwner) {
      setCalendarPopover(null)
      setSharedDetail({course,date})
      return
    }
    if (!course || !schedule || settingsSaving || courseEditBusyRef.current) return
    setCourseEditError('')
    setCalendarPopover(null)
    setCourseEditDialog({ course, date, termId: schedule.term_id,
      account: courseAccount(), accountRevision: localDataClearRevision.current })
  }

  async function updateCourseDeletion(record = null, scope = 'once') {
    if (courseEditBusyRef.current || settingsSaving || (!record && !courseEditDialog)) return
    if (!record && (courseEditDialog.course.event_kind === 'exam' || courseEditDialog.course.sharedOwner)) return
    const selection = courseEditDialog
    const account = record ? courseAccount() : selection.account
    const accountRevision = localDataClearRevision.current
    if (!record && (selection.accountRevision !== accountRevision || selection.termId !== schedule?.term_id
      || selection.account !== courseAccount())) {
      setCourseEditError('课程已变化，请重新选择。')
      return
    }
    courseEditBusyRef.current = true
    setCourseEditBusy(true)
    setCourseEditError('')
    const editRevision = ++courseEditRevisionRef.current
    try {
      const payload = courseEditRequest(account, record?.term_id || selection.termId,
        record?.id || selection.course.id, record || scope === 'whole' ? null : selection.date)
      const response = await command(record ? 'restore_schedule_course' : 'delete_schedule_course', payload)
      if (accountRevision !== localDataClearRevision.current || editRevision !== courseEditRevisionRef.current
        || account !== courseAccount()) return
      courseEditRevisionRef.current += 1
      setSchedule(response.schedule)
      setCourseDeletions(response.deletions || [])
      setTodaySlots([])
      setForecastSlots(null)
      setCourseEditDialog(null)
    } catch (editError) {
      if (accountRevision === localDataClearRevision.current && account === courseAccount()) {
        setCourseEditError(normalizeError(editError) || '操作失败，请重试。')
      }
    } finally {
      if (accountRevision === localDataClearRevision.current && account === courseAccount()) {
        courseEditBusyRef.current = false
        setCourseEditBusy(false)
      }
    }
  }

  async function openCourseRecovery() {
    if (courseEditBusyRef.current || settingsSaving) return
    setCourseRecoveryOpen(true)
    setCourseEditError('')
    setCourseEditBusy(true)
    courseEditBusyRef.current = true
    const accountRevision = localDataClearRevision.current
    const editRevision = courseEditRevisionRef.current
    try {
      const response = await command('load_course_deletions')
      if (accountRevision !== localDataClearRevision.current || editRevision !== courseEditRevisionRef.current) return
      setCourseDeletions(response.deletions || [])
    } catch (editError) {
      if (accountRevision === localDataClearRevision.current) setCourseEditError(normalizeError(editError))
    } finally {
      if (accountRevision === localDataClearRevision.current) {
        courseEditBusyRef.current = false
        setCourseEditBusy(false)
      }
    }
  }

  const sampleDataActive = isBrowserPreview()

  return (
    <main ref={appShellRef} className="app-shell" lang={uiLanguage} dir={uiDirection(uiLanguage)}
      data-language-transition={languageTransition.overlay.phase}>
      <div className="app-frame">
        <aside className="side-nav">
          <div className="side-brand">
            {sampleDataActive && <SampleDataIndicator t={t} />}
            <p className="eyebrow">BUPT</p>
            <strong>Where To Study</strong>
          </div>
          <nav className="app-nav" aria-label={t('应用导航')}>
            {NAV_ITEMS.map(({ id, label, Icon }) => (
              <button
                key={id}
                type="button"
                className={activePage === id ? 'active' : ''}
                onClick={() => {
                  setFavoriteManagerOpen(false)
                  setActivePage(id)
                }}
                aria-label={t(label)}
                aria-keyshortcuts={`Alt+${NAV_ITEMS.findIndex((item) => item.id === id) + 1}`}
                title={t(label)}
              >
                <Icon size={17} />
                <span className="nav-label">{t(label)}</span>
              </button>
            ))}
          </nav>
        </aside>

        <section
          ref={pageContentRef}
          key={activePage}
          className={`page-content ${activePage}-page-content ${activePage === 'calendar' && calendarView === 'month' ? 'calendar-month-page' : ''}`}
        >
          <header className={`topbar ${activePage}-topbar${sampleDataActive ? ' has-sample-data-indicator' : ''}`}>
            {sampleDataActive && <SampleDataIndicator t={t} />}
            {activePage === 'settings' && favoriteManagerOpen ? (
              <div className="favorite-topbar-title">
                <button type="button" onClick={() => setFavoriteManagerOpen(false)} aria-label={t('返回设置')}>
                  <ChevronLeft size={20} />
                </button>
                <div>
                  <p className="eyebrow">Where To Study</p>
                  <h1>{t('收藏管理')}</h1>
                </div>
              </div>
            ) : (
              <div>
                <p className="eyebrow">{activePage === 'calendar' ? 'BUPT Classroom Planner' : 'Where To Study'}</p>
                <h1>{activePage === 'calendar'
                  ? calendarHeaderTitle
                  : activePage === 'query'
                    ? t('综合查询')
                  : activePage === 'courses'
                    ? t('课程')
                  : activePage === 'settings'
                    ? t('设置')
                    : t('联动查询')}</h1>
                {activePage === 'calendar' ? <p className="calendar-week-context">{calendarWeekContext}</p> : null}
              </div>
            )}
            {activePage === 'calendar' ? (
              <div className="calendar-toolbar-actions">
                {!picking.enabled && <button type="button" className="activity-add"
                  onClick={() => openActivity()} disabled={activityLibrary.error || loadingTasks.includes('clear-local-data')}
                  aria-label={t('添加活动')} title={t('添加活动')}>
                  <CalendarPlus size={17} aria-hidden="true" /><span>{t('添加活动')}</span>
                </button>}
                <div className="calendar-view-switch" aria-label={t('日历视图')}>
                  {CALENDAR_VIEWS.map((view) => (
                    <button
                      key={view.id}
                      type="button"
                      className={calendarView === view.id ? 'active' : ''}
                      onClick={() => chooseCalendarView(view.id)}
                      aria-keyshortcuts={view.id[0].toUpperCase()}
                    >
                      {t(view.label)}
                    </button>
                  ))}
                </div>
              </div>
            ) : activePage === 'planner' ? (
              <div className="status-pill">
                <Clock3 size={16} />
                <span>{roomDate}</span>
              </div>
            ) : null}
          </header>

          {error ? (
            <div className="notice error">
              <AlertTriangle size={18} />
              <span>{t(error)}</span>
            </div>
          ) : null}

          {activePage === 'query' ? (
            <QueryHub
              key={`academic-query:${localDataClearRevision.current}:${assignmentCredentialRevisionRef.current}`}
              command={command}
              favoriteItems={favoriteDeadlines}
              isFavorite={isFavoriteDeadline}
              language={uiLanguage}
              onToggleFavorite={toggleFavoriteDeadline}
              hasAcademicAccount={!hasTauriRuntime() || settings.hasSavedPassword}
              examSnapshot={schedule?.exam_schedule}
              holidayDataByYear={holidayDataByYear}
              onOpenAccount={() => setActivePage('settings')}
              t={t}
            />
          ) : null}

          {activePage === 'courses' ? <CourseHub
            key={`courses:${localDataClearRevision.current}:${assignmentCredentialRevisionRef.current}`}
            command={command} language={uiLanguage} hasAcademicAccount={!hasTauriRuntime() || settings.hasSavedPassword}
            courseDataOwner={courseDataOwner.current}
            modalRootRef={appShellRef}
            qmplusEnabled={settings.qmplusEnabled}
            examSnapshot={schedule?.exam_schedule} scheduleTermId={schedule?.term_id} onOpenAccount={()=>setActivePage('settings')}
          /> : null}

          {activePage === 'planner' ? (
        <>
        {settings.weatherEnabled ? (
          <WeatherStrip
            weather={matchesCampusWeather(weather, queryCampusId, todayDate) ? weather : null}
            loading={weatherLoading}
            error={weatherError}
            onRetry={() => loadWeather(queryCampusId)}
            language={uiLanguage}
            t={t}
          />
        ) : null}
        <div className="workspace planner-workspace">
          <aside className="control-panel">
            <section className="panel planner-query-panel">
              <div className="panel-title">
                <CalendarDays size={18} />
                <h2>{t('查询条件')}</h2>
              </div>
              <ClassroomWeekdays days={roomDays} date={roomDate} language={uiLanguage} t={t}
                onChange={value=>{if (value!==roomDate) {setRoomDateChoice(value);setForecastSlots(null)}}}/>
              <div className="campus-options" aria-label={t('查询校区')}>
                {(metadata.campuses || []).map((campus) => (
                  <button
                    key={campus.id}
                    type="button"
                    className={queryCampusId === campus.id ? 'active' : ''}
                    onClick={() => {
                      setQueryCampusId(campus.id)
                      clearBuildingSelections()
                    }}
                  >
                    {campus.name}
                  </button>
                ))}
              </div>
              <button
                type="button"
                className="planner-refresh-button"
                onClick={isForecast ? forecast.retry : todayAvailability.retry}
                disabled={isForecast ? forecast.loading : !settingsLoaded || settingsSaving
                  || todayAvailability.loading || loadingTasks.includes('clear-local-data')}
              >
                {(isForecast ? forecast.loading : todayAvailability.loading) ? <Loader2 className="spin" size={17} /> : <RefreshCw size={17} />}
                {isForecast ? t('刷新') : todayAvailability.loading ? t('正在获取当天空教室…') : t('获取空教室信息')}
              </button>
            </section>

            <PlannerSummary
              className="planner-summary-desktop"
              isForecast={isForecast}
              dayCoursesCount={plannerWeekState.dayCourses.length}
              freeSlotsCount={freeSlots.length}
              matchingRoomsCount={!isForecast && !classrooms ? '—' : needsBuildingSelection || needsSlotSelection ? 0 : filteredRooms.length}
              t={t}
            />

          </aside>

          <section className="main-grid">
            <section className="panel wide planner-slot-panel">
              <div className="panel-title">
                <Clock3 size={18} />
                <h2>{t('节次筛选')}</h2>
              </div>
              {canUsePersonalSchedule && <div className="planner-switch-row">
                <span>{t('使用个人课表排除已有课程')}</span>
                <button
                  type="button"
                  className="settings-switch"
                  role="switch"
                  aria-checked={usePersonalSchedule}
                  aria-label={t('使用个人课表排除已有课程')}
                  onClick={togglePersonalSchedule}
                ><span aria-hidden="true" /></button>
              </div>}
              <div className="mini-actions planner-slot-actions">
                <button
                  type="button"
                  onClick={() => {
                    setSelectedSlots(freeSlots)
                  }}
                >
                  {t('选中空闲')}
                </button>
                <button
                  type="button"
                  onClick={() => {
                    setSelectedSlots([])
                  }}
                >
                  {t('清空')}
                </button>
                {!isForecast && <button type="button" className="skip-past" aria-pressed={skipPast}
                  onClick={() => setSkipPast(value => !value)}>
                  {t('排除已过节次')}
                </button>}
              </div>
              <div className="slot-grid">
                {slotMeta.map((slot) => {
                  const personalCourseSlot = plannerWeekState.busySlots.includes(slot.index)
                  const busy = busySlots.includes(slot.index)
                  const past = pastSlots.has(slot.index)
                  const selected = selectedSlots.includes(slot.index)
                  return (
                    <button
                      key={slot.index}
                      type="button"
                      className={`slot-cell ${past ? 'past' : busy ? 'busy' : 'free'} ${selected ? 'selected' : ''}`}
                      onClick={() => toggleSlot(slot.index)}
                      disabled={past || busy}
                      title={past ? t('排除已过节次') : busy ? t('个人课表占用') : personalCourseSlot ? t('个人课程时间，已纳入筛选') : canUsePersonalSchedule ? t('个人空闲，可筛选教室') : undefined}
                    >
                      <span>{uiFormat(uiLanguage, '第 %1$s 节', [slot.label])}</span>
                      <small>{slot.start}-{slot.end}</small>
                    </button>
                  )
                })}
              </div>
              <p className="muted">
                {formatUiCalendarWeek(roomDate, uiLanguage)} · {(!isForecast || plannerWeekState.weekNumber > 0) && <>{formatUiTeachingWeek(plannerWeekState.weekNumber, uiLanguage)} · </>} {t('节次筛选')}:
                {selectedRanges.length ? selectedRanges.map((range) => range.label).join(' / ') : t('未选择')}
              </p>
            </section>

            <section className="panel planner-courses-panel">
              <div className="panel-title">
                <CalendarDays size={18} />
                <h2>{isForecast ? roomDate+' · '+t('课程') : t('当天课程')}</h2>
              </div>
              <div className="course-list">
                {plannerWeekState.dayCourses.length ? plannerWeekState.dayCourses.map((course) => (
                  <article key={course.id} className="course-row">
                    <div>
                      <button type="button" className="course-edit-link" onClick={() => openCourseDetails(course, roomDate)}><strong><CourseName course={course} t={t} /></strong></button>
                      <span>{course.teacher || t('教师未标注')}</span>
                    </div>
                    <div>
                      <span>{course.event_kind === 'exam' ? courseTimeLabel(course, slotMeta, t('无时间')) : course.time_range}</span>
                      <span>{course.room || t('地点未标注')}</span>
                    </div>
                  </article>
                )) : (
                  <div className="empty-state">{t('暂无课程')}</div>
                )}
              </div>
            </section>

            <section className="panel planner-buildings-panel">
              <div className="panel-title">
                <Building2 size={18} />
                <h2>{t('教学楼')}</h2>
              </div>
              <div className="building-list">
                {buildings.length ? buildings.map((building) => (
                  <button
                    key={building}
                    type="button"
                    className={selectedBuildings.includes(building) ? 'active' : ''}
                    onClick={() => toggleBuilding(building)}
                  >
                    <MapPin size={15} />
                    {displayBuildingName(building)}
                  </button>
                )) : <div className="empty-state">{t('暂无教学楼')}</div>}
              </div>
            </section>

            <section className="panel wide planner-results-panel">
              <div className="panel-title">
                <CheckCircle2 size={18} />
                <h2>{t('空教室结果')}</h2>
                {(isForecast ? forecast.rooms?.length > 0 : classrooms?.realtime) && <span className="room-origin" data-estimated={isForecast}>
                  {t(isForecast ? '推测' : classrooms.provider === 'browser-preview' ? '示例数据' : '真实数据')}
                </span>}
              </div>
              {!isForecast && classrooms?.fetched_at && <p className="query-source-note">
                {t('更新时间')} · <bdi>{assignmentTime(classrooms.fetched_at)}</bdi> · {t('北京时间')}
              </p>}
              <ClassroomResults forecast={isForecast ? forecast : null} today={isForecast ? null : todayAvailability} rooms={filteredRooms}
                needsBuildingSelection={needsBuildingSelection} selected={selectedSlots} slots={slotMeta} t={t}/>
            </section>
          </section>

          <PlannerSummary
            className="planner-summary-mobile"
            isForecast={isForecast}
            dayCoursesCount={plannerWeekState.dayCourses.length}
            freeSlotsCount={freeSlots.length}
            matchingRoomsCount={!isForecast && !classrooms ? '—' : needsBuildingSelection || needsSlotSelection ? 0 : filteredRooms.length}
            t={t}
          />
        </div>
        </>
          ) : null}

          {activePage === 'calendar' ? (
        <section className="calendar-page">
          {activityLibrary.error && <p className="notice error" role="alert">{t('活动加载失败')}</p>}
          <div
            className={`teaching-calendar-layout ${calendarView === 'month' && compactCalendarLayout ? 'month-gesture-surface' : ''}`}
            role={calendarView === 'month' && compactCalendarLayout ? 'region' : undefined}
            tabIndex={calendarView === 'month' && compactCalendarLayout ? 0 : undefined}
            aria-label={calendarView === 'month' && compactCalendarLayout ? t('月历') : undefined}
            aria-expanded={calendarView === 'month' && compactCalendarLayout ? monthExpanded : undefined}
            onKeyDown={calendarView === 'month' && compactCalendarLayout ? handleMonthCalendarKeyDown : undefined}
          >
            {calendarView === 'month' && compactCalendarLayout ? (
              <button
                type="button"
                className="assistive-only month-expansion-accessibility-action"
                tabIndex={-1}
                aria-controls="teaching-month-calendar"
                aria-expanded={monthExpanded}
                onClick={() => {
                  if (Date.now() < suppressCalendarClickUntilRef.current) return
                  changeMonthExpansion(!monthExpanded)
                }}
              >
                {monthExpanded ? t('收起月历') : t('展开月历')}
              </button>
            ) : null}
            <section className="teaching-calendar-main">
              <div className="calendar-action-strip">
                <div className="calendar-navigation-actions">
                  <button type="button" className="calendar-icon-button" onClick={() => moveCalendar(-1)} aria-label={t('上一段')} aria-keyshortcuts="PageUp Alt+ArrowLeft">‹</button>
                  <input
                    type="date"
                    value={calendarDate}
                    min="2000-01-01"
                    max="2099-12-31"
                    onChange={chooseCalendarDateFromInput}
                  />
                  <button type="button" className="calendar-today-button" onClick={() => chooseCalendarDate(todayDate)} aria-keyshortcuts="Home">{t('今天')}</button>
                  <button type="button" className="calendar-icon-button" onClick={() => moveCalendar(1)} aria-label={t('下一段')} aria-keyshortcuts="PageDown Alt+ArrowRight">›</button>
                </div>
                <div className="calendar-data-actions">
                  <button type="button" className="calendar-pick-open" aria-label={picking.enabled ? pickedCount : t('多选日程')}
                    title={t('长按日程可多选分享')} onClick={() => picking.setPicker(calendarDate)}>
                    <CheckCircle2 size={16} aria-hidden="true"/>
                    {picking.enabled ? <span role="status">{pickedCount}</span> : t('多选日程')}
                  </button>
                  {picking.enabled ? <>
                    <button type="button" className="calendar-pick-share" onClick={previewPicked}>
                      <Share2 size={16} aria-hidden="true"/>{t('分享所选')}
                    </button>
                    <button type="button" onClick={picking.clear}>{t('取消多选')}</button>
                  </> : <>
                    <button type="button" disabled={settingsSaving} onClick={()=>{setCalendarPopover(null);setSharingOpen(true)}}>
                      <Share2 size={16} aria-hidden="true"/>{t('课表分享')}
                      {sharedCount > 0 && <span className="shared-count">{sharedCount}</span>}
                    </button>
                    <button type="button" onClick={loadSchedule} disabled={!settingsLoaded || settingsSaving || !!loading}
                      aria-label={t('获取/刷新个人课表')} title={t('获取/刷新个人课表')}>
                      {loading === 'schedule' ? <Loader2 className="spin" size={16} /> : <RefreshCw size={16} />}
                      {t(compactCalendarLayout ? '刷新' : '获取/刷新个人课表')}
                    </button>
                    {metadata.supports_calendar_import ? (
                      <div className="calendar-import-actions">
                        <button type="button" onClick={importSystemCalendar} disabled={settingsSaving || !!loading || !courses.length}>
                          {loading === 'calendar-import' ? <Loader2 className="spin" size={16} /> : <CalendarPlus size={16} />}
                          {t('导入苹果日历')}
                        </button>
                        <button type="button" onClick={importFavoriteDeadlines} disabled={settingsSaving || !!loading || !favoriteDeadlines.length}>
                          {loading === 'favorite-calendar-import' ? <Loader2 className="spin" size={16} /> : <Star size={16} />}
                          {t('导入已收藏日程')}
                        </button>
                      </div>
                    ) : null}
                  </>}
                </div>
              </div>
              {holidayDataByYear[calendarDate.slice(0, 4)]?.items?.length === 0 && (
                <p className="calendar-export-note" role="status">{t('节假日数据暂不可用')}</p>
              )}
              {calendarImportedPath ? (
                <p className="calendar-export-note">{t('已生成日历文件并打开苹果日历：')}{calendarImportedPath}</p>
              ) : null}

              <div ref={calendarTransitionHostRef} className="calendar-transition-host">
                {calendarView === 'day' || calendarView === 'week' ? (
                  <div
                    ref={calendarAnimatedSurfaceRef}
                    key={calendarSurfaceKey(calendarView, calendarDate)}
                    className={`time-calendar calendar-swipe-surface ${calendarView === 'day' ? 'single-day' : 'week-calendar'} ${visibleAllDayItems ? 'has-all-day' : ''} ${calendarMotion ? `calendar-motion-${calendarMotion}` : ''}`}
                    style={{ '--day-count': visibleCalendarDays.length,'--deadline-timeline-scale':timelineHours.scale }}
                    onTouchStart={beginCalendarSwipe}
                    onTouchEnd={finishCalendarSwipe}
                    onTouchCancel={cancelCalendarSwipe}
                    onPointerDown={beginCalendarPointerSwipe}
                    onPointerMove={updateCalendarPointerSwipe}
                    onPointerUp={finishCalendarPointerSwipe}
                    onPointerCancel={cancelCalendarPointerSwipe}
                  >
                    <div className="time-corner" style={{ gridColumn: '1 / span 2', gridRow: 1 }} />
                    {visibleCalendarDays.map((dateString, dayIndex) => {
                      const date = dateFromString(dateString)
                      const dayState = calendarStateFor(dateString)
                      return (
                        <button
                          key={`head-${dateString}`}
                          type="button"
                          className={`time-day-head ${dateString === calendarDate ? 'selected' : ''} ${dateString === todayDate ? 'today' : ''}`}
                          style={{ gridColumn: dayIndex + 3, gridRow: 1 }}
                          aria-label={`${formatUiCourseDate(dateString, uiLanguage)} · ${dayState.dayCourses.length ? uiFormat(uiLanguage, '%d 门课', [dayState.dayCourses.length]) : t('无课程')}`}
                          onClick={() => chooseCalendarDate(dateString)}
                        >
                          <span>{uiWeekdayLabels[(date.getDay() + 6) % 7]}</span>
                          <strong data-mobile-day={date.getDate()}>{date.getMonth() + 1}/{date.getDate()}</strong>
                          <small>{dayState.dayCourses.length ? uiFormat(uiLanguage, '%d 门课', [dayState.dayCourses.length]) : t('无课程')}</small>
                          {dayState.dayCourses.length ? (
                            <div className="calendar-day-tags">
                              <i aria-hidden="true" />
                            </div>
                          ) : null}
                        </button>
                      )
                    })}
                    {visibleAllDayItems ? (
                      <>
                        <div className="time-all-day-label" style={{ gridColumn: '1 / span 2', gridRow: 2 }}>{t('全天')}</div>
                        {visibleCalendarDays.map((dateString, dayIndex) => {
                          const summary = summarizeMonthEntries(allDayEntriesFor(dateString), 2)
                          return (
                            <div
                              key={`all-day-${dateString}`}
                              className="time-all-day-cell"
                              style={{ gridColumn: dayIndex + 3, gridRow: 2 }}
                              data-selected={dateString === calendarDate}
                              role="button"
                              tabIndex={0}
                              aria-label={formatUiCourseDate(dateString, uiLanguage)}
                              onClick={() => chooseCalendarDate(dateString)}
                              onKeyDown={(event) => {
                                if (event.target !== event.currentTarget) return
                                if (event.key === 'Enter' || event.key === ' ') {
                                  event.preventDefault()
                                  chooseCalendarDate(dateString)
                                }
                              }}
                            >
                              {summary.visible.map((item) => {
                                const label = item.activity || item.type === 'holiday' || item.type === 'workday'
                                  ? item.label
                                  : `${supplementalEntryPrefix(item, t)} ${item.label}`
                                const content = (
                                  <>
                                    <span>{label}</span>
                                    {item.time ? <time>{item.time}</time> : null}
                                  </>
                                )
                                return item.url ? (
                                  <a
                                    key={`${dateString}-${item.key}`}
                                    className={`time-all-day-item ${item.type}`}
                                    {...pickProps(item, dateString)}
                                    href={item.url}
                                    target="_blank"
                                    rel="noreferrer"
                                    title={`${item.label} · ${item.time || t('时间待定')}`}
                                    onClick={(event) => event.stopPropagation()}
                                  >{content}</a>
                                ) : (
                                  <button
                                    data-activity-id={item.activity?.id}
                                    key={`${dateString}-${item.key}`}
                                    type="button"
                                    className={`time-all-day-item ${item.type}`}
                                    {...pickProps(item, dateString)}
                                    title={`${item.label} · ${item.time || t('时间待定')}`}
                                    aria-label={`${item.label} · ${t(item.assignmentItem ? '课程详情' : '打开全天日程详情')}`}
                                    onClick={(event) => {
                                      event.stopPropagation()
                                      if (item.activity) openActivity(item.activity)
                                      else if (item.assignmentItem) setCalendarAssignmentDetail(item.assignmentItem)
                                      else setCalendarAgendaDialog({ date: dateString, sourceView: calendarView })
                                    }}
                                  >{content}</button>
                                )
                              })}
                              {summary.hiddenCount ? (
                                <button
                                  type="button"
                                  className="time-all-day-overflow"
                                  aria-label={`${formatUiCourseDate(dateString, uiLanguage)} · ${uiFormat(uiLanguage, '查看其余 %lld 项全天日程', [summary.hiddenCount])}`}
                                  onClick={(event) => {
                                    event.stopPropagation()
                                    setCalendarAgendaDialog({ date: dateString, sourceView: calendarView })
                                  }}
                                >+{summary.hiddenCount}</button>
                              ) : null}
                            </div>
                          )
                        })}
                      </>
                    ) : null}
                    <CalendarTimeAxis start={timelineHours.start * 60} end={timelineHours.end * 60}
                      breakMinutes={calendarBreakMinutes} currentMinute={currentTimeLine?.minute} language={uiLanguage}
                      style={{ gridColumn: 1, gridRow: visibleAllDayItems ? 3 : 2 }} />
                    <div className="slot-time-labels" style={{ gridColumn: 2, gridRow: visibleAllDayItems ? 3 : 2 }}>
                      <div className="slot-axis-grid-lines" aria-hidden="true">
                        {calendarHours.map((hour) => {
                          const top = (((hour * 60) - timelineHours.start * 60) / ((timelineHours.end - timelineHours.start) * 60)) * 100
                          return <i key={`axis-hour-${hour}`} className="hour-line" style={{ top: `${top}%` }} />
                        })}
                        {calendarSlotBoundaryMinutes.map((minute) => {
                          const top = ((minute - timelineHours.start * 60) / ((timelineHours.end - timelineHours.start) * 60)) * 100
                          return <i key={`axis-slot-${minute}`} className="slot-boundary-line" style={{ top: `${top}%` }} />
                        })}
                      </div>
                      {slotMeta.map((slot) => {
                        const start = parseTimeMinutes(slot.start)
                        const end = parseTimeMinutes(slot.end)
                        const top = ((start - timelineHours.start * 60) / ((timelineHours.end - timelineHours.start) * 60)) * 100
                        const height = Math.max(((end - start) / ((timelineHours.end - timelineHours.start) * 60)) * 100, 4)
                        return (
                          <span key={slot.index} style={{ top: `${top}%`, height: `${height}%` }}>
                            <strong>{uiFormat(uiLanguage, '第 %1$s 节', [slot.label])}</strong>
                            <small aria-label={`${slot.start}–${slot.end}`}>
                              <span>{slot.start}</span><span className="slot-range-dash">–</span><span>{slot.end}</span>
                            </small>
                          </span>
                        )
                      })}
                    </div>
                    {visibleCalendarDays.map((dateString, dayIndex) => {
                      const dayState = calendarStateFor(dateString)
                      const lane = timeLanes.get(dateString)
                      const visibleStart = timelineHours.start * 60
                      const visibleEnd = timelineHours.end * 60
                      const visibleRange = visibleEnd - visibleStart
                      const dayDeadlines = visibleDeadlineMoments.filter(group => group.date === dateString)
                      return (
                        <div
                          key={`lane-${dateString}`}
                          className={`time-day-lane ${dateString === calendarDate ? 'selected' : ''}`}
                          style={{ gridColumn: dayIndex + 3, gridRow: visibleAllDayItems ? 3 : 2 }}
                          role="button"
                          tabIndex={0}
                          aria-label={formatUiCourseDate(dateString, uiLanguage)}
                          onClick={(event) => {
                            if (event.target instanceof Element && event.target.closest('.time-course-block, .time-deadline-marker, .time-deadline-badge')) return
                            chooseCalendarDate(dateString)
                          }}
                          onKeyDown={(event) => {
                            if (event.target !== event.currentTarget) return
                            if (event.key === 'Enter' || event.key === ' ') {
                              event.preventDefault()
                              chooseCalendarDate(dateString)
                            }
                          }}
                        >
                          <div className="time-grid-lines" aria-hidden="true">
                            {calendarHours.map((hour) => {
                              const top = (((hour * 60) - visibleStart) / visibleRange) * 100
                              return <span key={`hour-${hour}`} className="hour-line" style={{ top: `${top}%` }} />
                            })}
                            {calendarSlotBoundaryMinutes.map((minute) => {
                              const top = ((minute - visibleStart) / visibleRange) * 100
                              return <span key={`slot-${minute}`} className="slot-boundary-line" style={{ top: `${top}%` }} />
                            })}
                          </div>
                          <div className="time-course-layer">
                            {currentTimeLine && dateString === todayDate ? (
                              <div className="current-time-line" style={{ top: `${currentTimeLine.top}%` }} aria-hidden="true" />
                            ) : null}
                            {lane.activities.map((activity, index) => {
                              const { startMinutes, endMinutes } = lane.bounds[index]
                              const duration = endMinutes - startMinutes
                              const height = duration / visibleRange * 100
                              const top = (startMinutes - visibleStart) / visibleRange * 100
                              const label = [t('个人活动'), activity.title, activity.start + '–' + activity.end, activity.location].filter(Boolean).join(' · ')
                              return <button key={activity.id} data-activity-id={activity.id} type="button"
                                className="time-course-block personal-activity"
                                data-short={duration < 30 || undefined}
                                style={{ top: `min(${top}%, calc(100% - ${MIN_ACTIVITY_HEIGHT}px))`,
                                  minHeight: MIN_ACTIVITY_HEIGHT, height: height + '%',
                                  ...lane.styles[dayState.dayCourses.length + index] }}
                                title={label} aria-label={label} {...pickProps({activity}, dateString)}
                                onClick={event => { event.stopPropagation(); openActivity(activity) }}>
                                <strong>{activity.title}</strong>
                                <span className="course-block-time">
                                  <span>{activity.start}–</span><span>{activity.end}</span>
                                </span>
                                {activity.location && <small className="course-block-place">{activity.location}</small>}
                              </button>
                            })}
                            {dayState.dayCourses.map((course, index) => {
                              const bounds = courseTimeBounds(course, slotMeta)
                              if (!bounds.timed) return null
                              const start = Math.max(bounds.startMinutes, visibleStart)
                              const end = Math.min(bounds.endMinutes, visibleEnd)
                              const top = ((start - visibleStart) / visibleRange) * 100
                              const height = ((end - start) / visibleRange) * 100
                              const periods = periodsByCourse.get(course)
                              const periodNote = periods && [t('每节下课时间'), ...periods.ends].join(' · ')
                              return (
                                <button
                                  key={`${dateString}-${course.id}-${index}`}
                                  type="button"
                                  className={`time-course-block ${course.event_kind === 'exam' ? 'exam' : ''}`}
                                  {...pickProps({course}, dateString)}
                                  data-shared={course.sharedOwner ? 'true' : undefined}
                                  data-periods={periods ? 'true' : undefined}
                                  style={{ top: `${top}%`, height: `${height}%`, ...lane.styles[index] }}
                                  title={`${course.name} · ${bounds.start}-${bounds.end} · ${course.room || t('地点未标注')}`}
                                  aria-label={[course.event_kind === 'exam' && t('考试'), course.name || t('课程名称未标注'),
                                    `${bounds.start}-${bounds.end}`, course.room || t('地点未标注'), course.teacher, periodNote].filter(Boolean).join(' · ')}
                                  onClick={(event) => {
                                    event.stopPropagation()
                                    chooseCalendarDate(dateString)
                                    openCourseDetails(course, dateString)
                                  }}
                                >
                                  <strong><CourseName course={course} t={t} /></strong>
                                  <span className="course-block-time">
                                    <span>{bounds.start}-</span><span>{bounds.end}</span>
                                  </span>
                                  <small className="course-block-place">
                                    <span>{course.room || t('地点未标注')}</span>
                                    {course.event_kind !== 'exam' ? <span>{course.teacher || t('教师未标注')}</span> : null}
                                  </small>
                                  {periods && <CoursePeriodMarks minutes={periods.breaks} timelineStart={visibleStart} timelineMinutes={visibleRange}
                                    deadlines={dayDeadlines.length ? visibleDeadlineMoments : null} />}
                                </button>
                              )
                            })}
                          </div>
                          <CalendarDeadlineMarkers pickProps={group => group.items.length === 1 ? pickProps(group.items[0], dateString) : {}}
                            groups={dayDeadlines}
                            start={visibleStart} end={visibleEnd} language={uiLanguage}
                            courses={dayState.dayCourses.map(course=>courseTimeBounds(course,slotMeta)).concat(lane.bounds)}
                            pixelsPerMinute={(compactCalendarLayout?1200:896)/((courseTimelineHours.end-courseTimelineHours.start)*60)}
                            onOpen={group=>{
                              if(group.items.length===1)setCalendarAssignmentDetail(group.items[0].assignmentItem)
                              else setCalendarDeadlineGroup({keys:group.keys||[group.key],limit:8})
                            }}/>
                        </div>
                      )
                    })}
                  </div>
                ) : null}

                {calendarView === 'month' ? (
                  <div
                    ref={calendarAnimatedSurfaceRef}
                    key={calendarSurfaceKey('month', calendarDate)}
                    className={`month-view ${compactCalendarLayout ? (monthExpanded ? 'expanded' : 'compact') : 'expanded desktop-month-view'} ${calendarMotion ? `calendar-motion-${calendarMotion}` : ''}`}
                    onPointerDown={compactCalendarLayout ? beginMonthPointerSwipe : undefined}
                    onPointerMove={compactCalendarLayout ? updateMonthPointerSwipe : undefined}
                    onPointerUp={compactCalendarLayout ? finishMonthPointerSwipe : undefined}
                    onPointerCancel={compactCalendarLayout ? cancelMonthPointerSwipe : undefined}
                  >
                    {!compactCalendarLayout ? (
                      <div className="desktop-month-weekdays">
                        {uiWeekdayLabels.map((label) => (
                          <span key={label} className="month-weekday">
                            {label}
                          </span>
                        ))}
                      </div>
                    ) : null}
                    <div
                      id="teaching-month-calendar"
                      className="calendar-swipe-surface month-calendar"
                      aria-label={t('月历')}
                      aria-expanded={compactCalendarLayout ? monthExpanded : undefined}
                    >
                      {compactCalendarLayout ? uiWeekdayLabels.map((label) => (
                        <span key={label} className="month-weekday">
                          <span className="month-weekday-mobile">{label}</span>
                          <span className="month-weekday-desktop">
                            {label}
                          </span>
                        </span>
                      )) : null}
                      {visibleCalendarDays.map((dateString) => {
                        const date = dateFromString(dateString)
                        const currentMonth = date.getMonth() === dateFromString(calendarDate).getMonth()
                        const dayState = calendarStateFor(dateString)
                        const calendarItems = calendarItemsFor(dateString)
                        const supplementalEntries = supplementalEntriesFor(dateString)
                        const personalEntries = activityEntriesFor(dateString)
                        const [, deadlineBorderSecondary] = calendarDeadlineBorderKinds(supplementalEntries)
                        const deadlineBorderPriority = calendarDeadlineBorderPriority(supplementalEntries)
                        const compactMarkers = Math.min(calendarItems.length + dayState.dayCourses.length + supplementalEntries.length + personalEntries.length, 3)
                        const monthAgendaEntries = [
                          ...personalEntries,
                          ...calendarItems.map((item) => ({
                            key: `${dateString}-${item.type}-${item.name}`,
                            label: `${t(item.type === 'holiday' ? '休' : '班')} ${item.name}`,
                            desktopLabel: item.name,
                            type: item.type,
                            time: '',
                          })),
                          ...dayState.dayCourses.map((course) => {
                            const bounds = courseTimeBounds(course, slotMeta)
                            return {
                              key: `${dateString}-${course.id}`,
                              label: course.event_kind === 'exam' ? `${t('考试')} · ${course.name}` : course.name,
                              desktopLabel: course.event_kind === 'exam' ? `${t('考试')} · ${course.name}` : course.name,
                              type: course.event_kind === 'exam' ? 'exam' : 'course',
                              course,
                              subtitle: [course.room, course.teacher].filter(Boolean).join(' · '),
                              time: bounds.timed ? `${bounds.start}-${bounds.end}` : t('无时间'),
                            }
                          }),
                          ...supplementalEntries.map((item) => ({
                            ...item,
                            key: `${dateString}-${item.key}`,
                            compactLabel: `${supplementalEntryPrefix(item, t)} ${item.label}`,
                            desktopLabel: `${supplementalEntryPrefix(item, t)} ${item.label}`,
                          })),
                        ]
                        const monthEntrySummary = summarizeMonthEntries(
                          monthAgendaEntries.map((item) => ({
                            ...item,
                            label: item.compactLabel || item.label,
                          })),
                          compactCalendarLayout ? 2 : desktopMonthEventRows,
                        )
                        return (
                          <div
                            key={dateString}
                            className={`month-cell ${currentMonth ? '' : 'muted-day'} ${calendarItems.length || supplementalEntries.length ? 'has-calendar-item' : ''} ${supplementalEntries.length ? 'has-supplement' : ''} ${hasCalendarItemType(calendarItems, 'holiday') ? 'has-holiday' : ''} ${hasCalendarItemType(calendarItems, 'workday') ? 'has-workday' : ''} ${deadlineBorderPriority ? `deadline-border-${deadlineBorderPriority}` : ''} ${deadlineBorderSecondary ? `deadline-border-inner-${deadlineBorderSecondary}` : ''} ${dateString === calendarDate ? 'selected' : ''} ${dateString === todayDate ? 'today' : ''}`}
                            onClick={() => chooseCalendarDate(dateString)}
                          >
                            <div className="month-cell-head">
                              {date.getDay() === 1 ? (
                                <span className="month-week-number">
                                  <span>{formatUiCalendarWeek(dateString, uiLanguage)}</span>
                                  <small>{formatUiTeachingWeek(dayState.weekNumber, uiLanguage)}</small>
                                </span>
                              ) : null}
                              <button
                                type="button"
                                className="month-cell-date-button"
                                aria-label={formatUiCourseDate(dateString, uiLanguage)}
                                onClick={(event) => {
                                  event.stopPropagation()
                                  chooseCalendarDate(dateString)
                                }}
                              >{date.getDate()}</button>
                            </div>
                            <div className="month-compact-markers" aria-hidden="true">
                              {Array.from({ length: compactMarkers }, (_, index) => <i key={index} />)}
                            </div>
                            <div className="month-cell-details">
                              <div className="month-agenda-entries">
                                {monthEntrySummary.visible.map((entry) => (
                                  <button
                                    key={entry.key}
                                    data-activity-id={entry.activity?.id}
                                    type="button"
                                    className={`month-entry ${entry.type}`}
                                    {...pickProps(entry, dateString)}
                                    title={entry.label}
                                    aria-label={entry.course || entry.activity
                                      ? entry.label
                                      : `${entry.label} · ${t('打开全天日程详情')}`}
                                    onClick={(event) => {
                                      event.stopPropagation()
                                      chooseCalendarDate(dateString)
                                      if (entry.activity) {
                                        openActivity(entry.activity)
                                      } else if (entry.course) {
                                        openCourseDetails(entry.course, dateString)
                                      } else {
                                        setCalendarAgendaDialog({
                                          date: dateString,
                                          sourceView: 'month',
                                          entries: allDayEntriesFor(dateString),
                                        })
                                      }
                                    }}
                                  >
                                    <span className="month-entry-title">
                                      <span className="month-entry-title-mobile">{entry.label}</span>
                                      <span className="month-entry-title-desktop">{entry.desktopLabel || entry.label}</span>
                                    </span>
                                    {entry.time ? <time>{String(entry.time).split('-')[0]}</time> : null}
                                  </button>
                                ))}
                              </div>
                              {monthEntrySummary.hiddenCount ? (
                                <button
                                  type="button"
                                  className="month-entry-overflow"
                                  aria-label={`${formatUiCourseDate(dateString, uiLanguage)} · ${t('当日日程')} +${monthEntrySummary.hiddenCount}`}
                                  onClick={(event) => {
                                    event.stopPropagation()
                                    chooseCalendarDate(dateString)
                                    setCalendarAgendaDialog({
                                      date: dateString,
                                      sourceView: 'month',
                                      entries: monthAgendaEntries,
                                    })
                                  }}
                                >
                                  <span className="month-overflow-mobile">+{monthEntrySummary.hiddenCount}</span>
                                  <span className="month-overflow-desktop">
                                    +{monthEntrySummary.hiddenCount}
                                  </span>
                                </button>
                              ) : null}
                            </div>
                          </div>
                        )
                      })}
                    </div>
                    {compactCalendarLayout ? (
                      <button
                        type="button"
                        className="month-expansion-handle"
                        aria-label={monthExpanded ? t('收起月历') : t('展开月历')}
                        aria-controls="teaching-month-calendar"
                        aria-expanded={monthExpanded}
                        onClick={() => {
                          if (Date.now() < suppressCalendarClickUntilRef.current) return
                          changeMonthExpansion(!monthExpanded)
                        }}
                      >
                        <span aria-hidden="true" />
                      </button>
                    ) : null}
                    <div className="month-detail-stack">
                      <SelectedDaySchedule pickProps={pickProps} date={calendarDate} weekState={calendarWeekState} slotMeta={slotMeta} language={uiLanguage} t={t} onCourseSelect={openCourseDetails} />
                      {!!activitiesFor(calendarDate).length && <section className="panel activity-day-list">
                        <div className="panel-title"><CalendarDays size={18}/><h2>{t('个人活动')}</h2></div>
                        {activityEntriesFor(calendarDate).map(renderActivity)}
                      </section>}
                      <AssignmentDeadlineCard pickProps={pickProps}
                        date={calendarDate}
                        response={assignmentsByDate[calendarDate]}
                        loading={assignmentsLoadingDate === calendarDate}
                        error={assignmentsErrorByDate[calendarDate] || ''}
                        onRetry={() => loadAssignments(calendarDate, true)}
                        t={t}
                      />
                      {settings.almanacEnabled ? (
                        <AlmanacCard
                          date={calendarDate}
                          almanac={almanacByDate[calendarDate]}
                          loading={almanacLoadingDate === calendarDate}
                          error={almanacErrorByDate[calendarDate] || ''}
                          onRetry={() => loadAlmanac(calendarDate, true)}
                          t={t}
                        />
                      ) : null}
                      {builtInDeadlineSourcesActive
                        || settings.customDeadlinesEnabled
                        || favoriteDeadlines.length ? (
                          <ContestDeadlineCard pickProps={pickProps}
                            date={calendarDate}
                            response={deadlinesByDate[calendarDate]}
                            items={enabledDeadlineItemsFor(calendarDate)}
                            loading={deadlinesLoadingDate === calendarDate
                              || customDeadlinesLoadingDate === calendarDate}
                            error={deadlinesErrorByDate[calendarDate]
                              || (settings.customDeadlinesEnabled
                                ? customDeadlinesErrorByDate[calendarDate] : '')
                              || ''}
                            enabledTypes={enabledDeadlineTypes}
                            isFavorite={isFavoriteDeadline}
                            onToggleFavorite={toggleFavoriteDeadline}
                            onRetry={() => {
                              void loadDeadlines(calendarDate, true)
                              void loadCalendarSupplements(
                                calendarDate,
                                calendarDate,
                                builtInDeadlineSourcesActive,
                                true,
                              )
                            }}
                            t={t}
                          />
                        ) : null}
                    </div>
                  </div>
                ) : null}

                {calendarView === 'year' ? (
                  <div
                    ref={calendarAnimatedSurfaceRef}
                    key={calendarSurfaceKey('year', calendarDate)}
                    className={`year-calendar ${calendarMotion ? `calendar-motion-${calendarMotion}` : ''}`}
                  >
                    {calendarYearMonths.map((month) => (
                      <section key={month.monthIndex} className="year-month">
                        <h3>{month.label}</h3>
                        <div className="mini-month-head">
                          {uiWeekdayLabels.map((label) => <span key={label}>{label}</span>)}
                        </div>
                        <div className="mini-month-grid">
                          {month.days.map((dateString) => {
                            const date = dateFromString(dateString)
                            const currentMonth = date.getMonth() === month.monthIndex
                            const courseCount = currentMonth ? scheduleLookup.courseCountFor(dateString) : 0
                            const personal = currentMonth ? activitiesFor(dateString) : []
                            const courseOpacity = yearCourseOpacity(courseCount)
                            const heatmap = calendarThemePalette && courseCount
                              ? colorThemeHeatmap(calendarThemePalette, courseOpacity) : null
                            const calendarItems = currentMonth ? calendarItemsFor(dateString) : []
                            const supplementalEntries = currentMonth ? supplementalEntriesFor(dateString) : []
                            const hasHoliday = hasCalendarItemType(calendarItems, 'holiday')
                            const hasWorkday = hasCalendarItemType(calendarItems, 'workday')
                            const hasAssignment = supplementalEntries.some((item) => item.type === 'assignment')
                            const hasSchoolNotice = supplementalEntries.some((item) => item.type === 'school-notice')
                            const publicDeadlineKind = calendarDeadlinePublicMarkerKind(supplementalEntries)
                            const hasPublicDeadline = Boolean(publicDeadlineKind)
                            const [, deadlineBorderSecondary] = calendarDeadlineBorderKinds(supplementalEntries)
                            const deadlineBorderPriority = calendarDeadlineBorderPriority(supplementalEntries)
                            return (
                              <button
                                key={dateString}
                                type="button"
                                className={`year-day-button ${currentMonth ? '' : 'muted-day'} ${courseCount ? 'has-course' : ''} ${hasHoliday ? 'has-holiday' : ''} ${hasWorkday ? 'has-workday' : ''} ${hasAssignment ? 'has-assignment' : ''} ${hasSchoolNotice ? 'has-school-notice' : ''} ${hasPublicDeadline ? 'has-public-deadline' : ''} ${deadlineBorderPriority ? `deadline-border-${deadlineBorderPriority}` : ''} ${deadlineBorderSecondary ? `deadline-border-inner-${deadlineBorderSecondary}` : ''} ${currentMonth && dateString === calendarDate ? 'selected' : ''} ${currentMonth && dateString === todayDate ? 'today' : ''}`}
                                style={courseCount ? {
                                  '--course-load-opacity': courseOpacity,
                                  '--course-load-background': heatmap?.background,
                                  '--course-load-text': heatmap?.text,
                                } : null}
                                aria-label={formatUiCourseDate(dateString, uiLanguage)}
                                title={[
                                  ...personal.map(activity => activity.title),
                                  ...calendarItems.map((item) => `${t(item.type === 'holiday' ? '休' : '班')} ${item.name}`),
                                  ...supplementalEntries.map((item) => `${supplementalEntryKind(item, uiLanguage, t)} ${item.label}`),
                                ].join(' / ')}
                                onClick={(event) => currentMonth && selectYearDate(event, dateString)}
                                onDoubleClick={(event) => currentMonth && openDesktopYearMonth(event, dateString)}
                              >
                                <span className={personal.length ? 'activity-date' : undefined}>{date.getDate()}</span>
                                {hasHoliday ? <em>{t('休')}</em> : null}
                                {hasWorkday ? <em className="workday">{t('班')}</em> : null}
                                {hasAssignment ? <em className="assignment">{t('作')}</em> : null}
                                {hasSchoolNotice ? <em className="school-notice">{t('赛')}</em> : null}
                                {hasPublicDeadline ? <em className={publicDeadlineKind}>D</em> : null}
                              </button>
                            )
                          })}
                        </div>
                      </section>
                    ))}
                  </div>
                ) : null}
              </div>
                {calendarView === 'year' && calendarPopover && calendarPopoverState ? (
                  <div
                    ref={calendarPopoverRef}
                    className="year-day-popover"
                    style={{ left: calendarPopover.x, top: calendarPopover.y }}
                    role="dialog"
                    aria-label={`${formatUiCourseDate(calendarPopover.date, uiLanguage)} ${t('全天日程')}`}
                    onWheel={(event) => event.stopPropagation()}
                  >
                    <header className="year-day-popover-header">
                      <span>{formatUiCourseDate(calendarPopover.date, uiLanguage)}</span>
                      <strong>{uiFormat(uiLanguage, '%d 门课', [calendarPopoverState.dayCourses.length])}</strong>
                      <small>{formatUiCalendarWeek(calendarPopover.date, uiLanguage)} · {formatUiTeachingWeek(calendarPopoverState.weekNumber, uiLanguage)}</small>
                    </header>
                    <div className="year-day-popover-scroll">
                    {calendarItemsFor(calendarPopover.date).length ? (
                      <div className="popover-holiday-list">
                        {calendarItemsFor(calendarPopover.date).map((item) => (
                          <span key={`${calendarPopover.date}-${item.type}-${item.name}`} className={item.type}>
                            {t(item.type === 'holiday' ? '休' : '班')} {item.name}
                          </span>
                        ))}
                      </div>
                    ) : null}
                    {activityEntriesFor(calendarPopover.date).map(renderActivity)}
                    {supplementalEntriesFor(calendarPopover.date).length ? (
                      <div className="popover-supplement-list">
                        {supplementalEntriesFor(calendarPopover.date).map((item) => {
                          const content = (
                            <>
                              <strong>{supplementalEntryKind(item, uiLanguage, t)} · {item.label}</strong>
                              <span>{item.subtitle || t('信息未标注')}</span>
                              <small>{item.time || t('时间待定')}</small>
                            </>
                          )
                          if (item.deadlineItem) {
                            return (
                              <article key={item.key} className={`${item.type} popover-favorite-row`}>
                                {item.url ? (
                                  <a {...pickProps(item, calendarPopover.date, false)} className="popover-event-main" href={item.url} target="_blank" rel="noreferrer">{content}</a>
                                ) : <div {...pickProps(item, calendarPopover.date, true)} className="popover-event-main">{content}</div>}
                                <button
                                  type="button"
                                  className={`deadline-favorite-button ${isFavoriteDeadline(item.deadlineItem) ? 'active' : ''}`}
                                  aria-label={isFavoriteDeadline(item.deadlineItem) ? t('取消收藏') : t('收藏')}
                                  aria-pressed={isFavoriteDeadline(item.deadlineItem)}
                                  onClick={() => toggleFavoriteDeadline(item.deadlineItem)}
                                ><Star size={16} fill={isFavoriteDeadline(item.deadlineItem) ? 'currentColor' : 'none'} /></button>
                              </article>
                            )
                          }
                          return item.url ? (
                            <a key={item.key} href={item.url} target="_blank" rel="noreferrer" className={item.type}>{content}</a>
                          ) : <article key={item.key} {...pickProps(item, calendarPopover.date, true)} className={item.type}>{content}</article>
                        })}
                      </div>
                    ) : null}
                    <div className="popover-course-list">
                      {calendarPopoverState.dayCourses.length ? calendarPopoverState.dayCourses.map((course) => {
                        const bounds = courseTimeBounds(course, slotMeta)
                        return (
                          <article key={`${calendarPopover.date}-${course.id}`}>
                            <button type="button" className="course-edit-link" {...pickProps({course}, calendarPopover.date)} onClick={() => openCourseDetails(course, calendarPopover.date)}><strong><CourseName course={course} t={t} /></strong></button>
                            <span>{courseTimeLabel(course, slotMeta, t('无时间'))}</span>
                            <small>{course.room || t('地点未标注')}</small>
                          </article>
                        )
                      }) : (
                        <p>{t('当天没有课程')}</p>
                      )}
                    </div>
                    </div>
                    <div className="popover-view-actions" aria-label={t('打开所选日期')}>
                      <button type="button" onClick={() => jumpFromYearPopover('day')}>{t('查看日')}</button>
                      <button type="button" onClick={() => jumpFromYearPopover('week')}>{t('查看周')}</button>
                      <button type="button" onClick={() => jumpFromYearPopover('month')}>{t('查看月')}</button>
                    </div>
                  </div>
                ) : null}
              </section>


          </div>
        </section>
          ) : null}

          {activePage === 'settings' && favoriteManagerOpen ? (
            <FavoriteDeadlineManager
              items={favoriteDeadlines}
              onRemove={toggleFavoriteDeadline}
              t={t}
            />
          ) : null}

          {activePage === 'settings' && !favoriteManagerOpen ? (
        <section className="settings-layout">
          <section className="panel settings-reference-notice" aria-label={t('数据参考提示')}>
            <strong>{t('显示数据仅供参考，请以实际情况为准。')}</strong>
            <span>{uiLanguage === 'en' ? '显示数据仅供参考，请以实际情况为准。' : 'Displayed data is for reference only; please rely on the actual official information.'}</span>
          </section>
          <div className="settings-column settings-primary-column">
            <section className="panel">
              <div className="panel-title"><KeyRound size={18} /><h2>{t('个人账号')}</h2></div>
              <label>
                {t('学号')}
                <input
                  value={settings.account}
                  onChange={(event) => updateSetting('account', event.target.value)}
                  onKeyDown={(event) => { if (event.key === 'Enter') saveCurrentSettings() }}
                  inputMode="numeric"
                  placeholder={t('请输入教务学号')}
                />
              </label>
              <label>
                {t('教务密码')}
                <input
                  value={settings.password}
                  onChange={(event) => updateSetting('password', event.target.value)}
                  onKeyDown={(event) => { if (event.key === 'Enter') saveCurrentSettings() }}
                  type="password"
                  placeholder={settings.hasSavedPassword ? t('已安全保存，留空保持不变') : t('输入后保存到系统凭据存储')}
                  autoComplete="new-password"
                  aria-describedby="academic-password-hint"
                />
              </label>
              <p id="academic-password-hint" className="account-password-hint">{t('填写能登录移动教务的密码，不一定与统一身份认证密码相同。部分账号的初始密码可能是 8 位出生日期（YYYYMMDD），请以本人实际设置为准。')}</p>
              <label>
                {t('教学云平台密码')}
                <input
                  value={settings.teachingCloudPassword}
                  onChange={(event) => updateSetting('teachingCloudPassword', event.target.value)}
                  onKeyDown={(event) => { if (event.key === 'Enter') saveCurrentSettings() }}
                  type="password"
                  autoComplete="new-password"
                  placeholder={settings.hasSavedTeachingCloudPassword && !settings.clearTeachingCloudPassword
                    ? t('独立密码已安全保存，留空保持不变') : t('未设置时使用教务密码')}
                  aria-describedby="teaching-cloud-password-hint"
                />
              </label>
              <p id="teaching-cloud-password-hint" className="account-password-hint">{t('用于获取课程作业，通常填写统一身份认证密码。此项选填：未单独设置时，应用会沿用教务密码。')}</p>
              <button type="button" className="secondary cloud-password-reset account-action-button" onClick={() => updateSetting('clearTeachingCloudPassword', true)} disabled={settingsSaving || courseEditBusy}>
                <KeyRound size={16} aria-hidden="true" />{t('改用教务密码')}
              </button>
              {settings.clearTeachingCloudPassword ? <p className="term-detect-note" role="status">{t('保存后将清除独立密码并使用教务密码')}</p> : null}
              <div className="field-group">
                {t('默认校区')}
                <div className="campus-options">
                  {(metadata.campuses || []).map((campus) => (
                    <button
                      key={campus.id}
                      type="button"
                      className={settings.campusId === campus.id ? 'active' : ''}
                      onClick={() => updateSetting('campusId', campus.id)}
                    >
                      {campus.name}
                    </button>
                  ))}
                </div>
              </div>
              <button type="button" className="primary settings-full-button" onClick={saveCurrentSettings} disabled={!settingsLoaded || settingsSaving || !!loading}>
                {settingsSaving ? <Loader2 className="spin" size={17} /> : <CheckCircle2 size={17} />} {t('保存设置')}
              </button>
              <button type="button" className="secondary settings-full-button" onClick={loadSchedule} disabled={!settingsLoaded || settingsSaving || !!loading}>
                {loading === 'schedule' ? <Loader2 className="spin" size={17} /> : <RefreshCw size={17} />} {t('获取/刷新个人课表')}
              </button>
              {settingsSaved ? <span className="settings-saved-note">{t('已保存')}</span> : null}
            </section>

            <QmplusLoginSettings language={uiLanguage} command={command} native={hasTauriRuntime()}
              enabled={settings.qmplusEnabled} onEnabledChange={setQMplusEnabled}
              featureBusy={qmplusFeatureSaving || !settingsLoaded}/>

            <section className="panel course-recovery-settings">
              <div className="panel-title"><CalendarDays size={18} /><h2>{t('已删除课程')}</h2></div>
              <p className="term-detect-note">{t('只修改本机个人课表，可在设置中恢复；不修改学校数据、作业 DDL 或已经导出的系统日历。')}</p>
              <button type="button" className="secondary settings-full-button" onClick={openCourseRecovery} disabled={!settingsLoaded || settingsSaving || courseEditBusy}>
                <RefreshCw size={17} />{t('恢复课程')}
              </button>
            </section>

            <section className="panel">
              <div className="panel-title"><CalendarDays size={18} /><h2>{t('学期设置')}</h2></div>
              <div className="settings-switch-row compact-switch-row">
                <strong>{t('自动检测当前学期')}</strong>
                <button
                  type="button"
                  className="settings-switch"
                  role="switch"
                  aria-checked={settings.automaticTermDetectionEnabled}
                  onClick={() => updateSetting('automaticTermDetectionEnabled', !settings.automaticTermDetectionEnabled)}
                ><span aria-hidden="true" /></button>
              </div>
              <label>
                {t('学期编号')}
                <input
                  value={settings.termId}
                  disabled={settings.automaticTermDetectionEnabled}
                  onChange={(event) => updateSetting('termId', event.target.value)}
                />
              </label>
              <label>
                {t('第一周周一')}
                <input
                  type="date"
                  value={settings.termStartDate}
                  min="2020-01-01"
                  max="2035-12-31"
                  disabled={settings.automaticTermDetectionEnabled}
                  onChange={(event) => updateSetting('termStartDate', event.target.value)}
                />
              </label>
              <p className="term-detect-note">
                {settings.automaticTermDetectionEnabled
                  ? t('启动或获取/刷新课表后，会自动应用教务返回的学期与开学日期。')
                  : t('已关闭自动检测，将使用上方手动填写的学期信息。')}
              </p>
              {!settings.automaticTermDetectionEnabled ? (
                <div className="mini-actions term-detect-actions">
                  <button type="button" className="secondary compact-button" onClick={() => {
                    const suggested = suggestTermForDate()
                    updateSetting('termId', suggested.termId)
                    updateSetting('termStartDate', suggested.termStartDate)
                  }}><CalendarDays size={15} />{t('按当前日期填写')}</button>
                  {termMatchesCurrentPeriod(settings.termId, settings.termStartDate) ? (
                    <span className="term-detect-ok">{t('✓ 与当前学期一致')}</span>
                  ) : isValidTermId(settings.termId) && isValidTermStartDate(settings.termStartDate) ? (
                    <span className="term-detect-hint">{t('当前设置与检测结果不同')}</span>
                  ) : null}
                </div>
              ) : null}
              <button type="button" className="secondary settings-full-button" onClick={saveTermSettings} disabled={!settingsLoaded || settingsSaving || !!loading}>
                <CheckCircle2 size={17} /> {t('保存学期设置')}
              </button>
            </section>
          </div>

          <div className="settings-column settings-secondary-column">
            <section className="panel settings-reminder">
              <div className="panel-title"><BellRing size={18} /><h2>{t('课程提醒')}</h2></div>
              <div className="settings-switch-row">
                <div>
                  <strong>{t('每日课程摘要')}</strong>
                  <span>{t('仅在当天有课时发送；课表更新或账号变更后会自动重排。')}</span>
                </div>
                <button
                  type="button"
                  className="settings-switch"
                  role="switch"
                  aria-checked={settings.dailyCourseNotificationsEnabled}
                  aria-label={t('每日课程摘要')}
                  disabled={settingsSaving}
                  onClick={() => updateSetting('dailyCourseNotificationsEnabled', !settings.dailyCourseNotificationsEnabled)}
                ><span aria-hidden="true" /></button>
              </div>
              <label>
                {t('提醒时间（北京时间）')}
                <input
                  type="time"
                  step="60"
                  disabled={settingsSaving}
                  aria-label={t('提醒时间（北京时间）')}
                  value={dailyCourseNotificationTime(settings.dailyCourseNotificationMinutes)}
                  onChange={(event) => {
                    const minutes = parseDailyCourseNotificationTime(event.target.value)
                    if (minutes !== null) updateSetting('dailyCourseNotificationMinutes', minutes)
                  }}
                />
              </label>
              <p className="term-detect-note">{t('时间按北京时间（UTC+8）计算；保存后生效，应用需在后台运行。')}</p>
              <div className="settings-switch-row">
                <div><strong>{t('课前提醒')}</strong><span>{t('默认提前 10 分钟；可添加多次提醒，与每日摘要分别开关。')}</span></div>
                <button type="button" className="settings-switch" role="switch" aria-label={t('课前提醒')}
                  aria-checked={settings.courseRemindersEnabled} disabled={settingsSaving}
                  onClick={() => updateSetting('courseRemindersEnabled', !settings.courseRemindersEnabled)}><span aria-hidden="true" /></button>
              </div>
              <p className="term-detect-note">{t('提醒次数')}：{settings.courseReminderMinutes.length} / 5</p>
              <div className="course-reminder-offsets">
                {settings.courseReminderMinutes.map((minutes, index) => (
                  <div className="course-reminder-offset" key={index}>
                    <label>{t('提前分钟')} {index + 1}
                      <input type="number" inputMode="numeric" min="1" max="1440" step="1" value={minutes}
                        aria-label={`${t('提前分钟')} ${index + 1}`} disabled={settingsSaving}
                        onChange={event => updateSetting('courseReminderMinutes', settings.courseReminderMinutes.map((value, i) =>
                          i === index ? (event.target.value === '' ? '' : Number(event.target.value)) : value))} />
                    </label>
                    <button type="button" className="secondary" disabled={settingsSaving || settings.courseReminderMinutes.length <= 1}
                      aria-label={`${t('删除提醒')} ${index + 1}`} onClick={() => updateSetting('courseReminderMinutes', settings.courseReminderMinutes.filter((_, i) => i !== index))}>
                      <Trash2 size={16} /><span>{t('删除提醒')}</span>
                    </button>
                  </div>
                ))}
              </div>
              <button type="button" className="secondary settings-full-button" disabled={settingsSaving || settings.courseReminderMinutes.length >= 5}
                onClick={() => {
                  const next = [5, 10, 15, 30, 60, 1].find(value => !settings.courseReminderMinutes.includes(value))
                  if (next !== undefined) updateSetting('courseReminderMinutes', [...settings.courseReminderMinutes, next])
                }}>{t('添加提醒')}</button>
              <p className="term-detect-note">{t('请设置 1 至 5 次不重复的课前提醒，每次提前 1 至 1440 分钟。')}</p>
              <p className="term-detect-note">{t('仅提醒有明确开始时间的课程及考试。关闭应用或休眠期间不能保证准时送达，已过期提醒不会补发。')}</p>
              <button type="button" className="secondary settings-full-button" onClick={saveReminderSettings} disabled={!settingsLoaded || settingsSaving || !!loading}>
                <CheckCircle2 size={17} /> {t('保存提醒设置')}
              </button>
              {reminderSettingsStatus ? <p className="term-detect-note" role="status">{t(reminderSettingsStatus)}</p> : null}
            </section>

            <section className="panel settings-daily-info">
              <div className="panel-title"><CalendarRange size={18} /><h2>{t('生活信息与 DDL')}</h2></div>
              <div className="settings-switch-row settings-readonly-color-row">
                <div>
                  <strong className="settings-color-label">
                    {t('课程作业 DDL')}
                    <i className="settings-color-dot assignment" aria-hidden="true" />
                  </strong>
                  <span>{t('课程作业会随账号自动同步，不提供单独关闭开关。')}</span>
                </div>
              </div>
              {[
                ['weatherEnabled', '校区天气', '在空教室联动查询上方显示默认折叠的今日、明日天气。', ''],
                ['almanacEnabled', '黄历信息', '在月视图日期详情中显示农历、干支与宜忌。', ''],
                ['competitionDeadlinesEnabled', '学科竞赛', '在统一 DDL 卡片中显示 Contest DDL 收录的公开学科竞赛截止日期。', 'competition-deadline'],
                ['conferenceDeadlinesEnabled', '学术会议', '在统一 DDL 卡片中显示学术会议与期刊专题的投稿截止日期。', 'conference-deadline'],
                ['schoolContestNoticesEnabled', '校内竞赛通知', '由脚本从学校内部网站公开通知页提取整理，并在统一 DDL 卡片中显示。', 'school-notice'],
                ['summerCampDeadlinesEnabled', '夏令营', '在统一 DDL 卡片中显示夏令营截止日期。', 'summer-camp-deadline'],
                ['hackathonDeadlinesEnabled', '黑客松', '在统一 DDL 卡片中显示黑客松截止日期。', 'hackathon-deadline'],
                ['customDeadlinesEnabled', '自定义日程', '从用户填写的 HTTPS JSON 接口获取日程；已收藏条目不受此开关影响。', 'custom-deadline'],
              ].map(([field, title, description, colorKind]) => (
                <div className="settings-switch-row" key={field}>
                  <div>
                    <strong className={colorKind ? 'settings-color-label' : undefined}>
                      {t(title)}
                      {colorKind ? <i className={`settings-color-dot ${colorKind}`} aria-hidden="true" /> : null}
                    </strong>
                    <span>{t(description)}</span>
                  </div>
                  <button
                    type="button"
                    className="settings-switch"
                    role="switch"
                    aria-checked={settings[field]}
                    aria-label={t(title)}
                    onClick={() => updateSetting(field, !settings[field])}
                  ><span aria-hidden="true" /></button>
                </div>
              ))}
              <label className="custom-deadline-url-field">
                {t('自定义日程 HTTPS 地址')}
                <input
                  type="url"
                  inputMode="url"
                  value={settings.customDeadlinesUrl}
                  placeholder="https://example.com/calendar.json"
                  onChange={(event) => updateSetting('customDeadlinesUrl', event.target.value)}
                  onKeyDown={(event) => { if (event.key === 'Enter') saveCurrentSettings() }}
                />
              </label>
              <button
                type="button"
                className="secondary settings-full-button favorite-manager-link"
                onClick={() => setFavoriteManagerOpen(true)}
              >
                <Star size={17} /> {t('收藏管理')} ({favoriteDeadlines.length})
              </button>
              <p className="settings-source-note">{t('天气、黄历、班车与 DDL 会标明第三方来源；学科竞赛、学术会议和脚本提取的校内通知由独立开关控制。')}</p>
            </section>

          <ColorThemeSettings controller={colorTheme} language={uiLanguage} />

          <section className="panel settings-language">
            <div className="panel-title"><Settings size={18} /><h2>{t('界面语言')}</h2></div>
            <label>
              <span>{t('界面语言')}</span>
              <select value={settings.uiLanguage} onChange={event => updateSetting('uiLanguage', event.target.value)}
                      aria-label={t('界面语言')} data-testid="settings-language-picker">
                <option value="system">{t('跟随系统')}</option>
                {UI_LANGUAGES.map(({code, name}) => <option key={code} value={code} lang={code}>{name}</option>)}
              </select>
            </label>
          </section>

          <section className="panel settings-about">
            <div className="panel-title">
              <Info size={18} />
              <h2>{t('关于本应用')}</h2>
            </div>
            <p>{t('Where To Study 是独立开发的非官方客户端，不由北京邮电大学运营，也不代表学校官方立场。')}</p>
            {desktopUpdatesSupported ? (
              <div className="desktop-update-settings" ref={desktopUpdateSettingsRef} tabIndex={-1}>
                <p>{t('当前版本')} {metadata.app_version}</p>
                {desktopAutomaticUpdates ? <div className="settings-switch-row">
                  <div>
                    <strong id="desktop-update-toggle-label">{t('自动检查更新')}</strong>
                    <p id="desktop-update-toggle-hint">{t('每天自动检查一次，仅获取公开版本信息。')}</p>
                  </div>
                  <button type="button" className="settings-switch" role="switch"
                    aria-labelledby="desktop-update-toggle-label" aria-describedby="desktop-update-toggle-hint"
                    aria-checked={desktopUpdate.enabled} disabled={loadingTasks.includes('clear-local-data')}
                    onClick={() => desktopUpdates.setEnabled(!desktopUpdate.enabled)}><span aria-hidden="true" /></button>
                </div> : null}
                <button type="button" className="secondary desktop-update-action"
                  disabled={desktopUpdate.status === 'checking' || loadingTasks.includes('clear-local-data')}
                  onClick={() => {
                    setDesktopReleaseLinkError(null)
                    void desktopUpdates.check()
                  }}>{t('检查更新')}</button>
                <div className="desktop-update-status" role="status">
                  {DESKTOP_UPDATE_STATUS_KEYS[desktopUpdate.status] ? t(DESKTOP_UPDATE_STATUS_KEYS[desktopUpdate.status]) : null}
                  {desktopUpdate.status === 'available' ? `${t('发现新版本')} ${desktopUpdate.result.version}` : null}
                </div>
                {desktopUpdate.result ? (
                  <div className="desktop-update-result">
                    {desktopUpdate.result.notes ? (
                      <><strong>{t('更新说明')}</strong><p>{desktopUpdate.result.notes}</p></>
                    ) : null}
                    <a href={desktopUpdate.result.url} target="_blank" rel="noreferrer" onClick={event => {
                      event.preventDefault()
                      setDesktopReleaseLinkError(null)
                      const current = desktopUpdate.result
                      void command('open_desktop_update_release', { version: current.version }).catch(() => {
                        if (desktopUpdates.getSnapshot().result === current) setDesktopReleaseLinkError(current)
                      })
                    }}>
                      <ExternalLink size={16} aria-hidden="true" />{t('查看详情')}
                    </a>
                    {desktopReleaseLinkError === desktopUpdate.result ? <p role="status">{t('无法打开链接')}</p> : null}
                  </div>
                ) : null}
              </div>
            ) : null}
            <div className="settings-about-actions">
              <button
                type="button"
                className="settings-privacy-link"
                onClick={(event) => {
                  privacyTriggerRef.current = event.currentTarget
                  setPrivacyPolicyOpen(true)
                }}
              >
                <ShieldCheck size={16} />
                {t('隐私说明')}
              </button>
              <a href={PROJECT_URL} target="_blank" rel="noreferrer">
                <ExternalLink size={16} />
                {t('GitHub 项目')}
              </a>
            </div>
          </section>

          <section className="panel settings-actions settings-local-data">
            <div className="panel-title">
              <HardDrive size={18} />
              <h2>{t('本地数据')}</h2>
            </div>
            <p className="settings-local-data-note">{t('清除已保存的教务账户与密码、个人课表、空教室、节假日缓存、自定义日程设置与收藏，并恢复本地设置。')} {t('已导入的好友课表也会删除。')} {t('个人活动也会删除。')}</p>
            <button
              type="button"
              className="danger"
              onClick={() => setClearConfirmationOpen(true)}
              disabled={settingsSaving || !!loading}
            >
              <Trash2 size={17} />
              {t('清除本地数据')}
            </button>
            {clearConfirmationOpen ? (
              <div className="clear-data-confirmation" role="alertdialog" aria-labelledby="clear-data-title">
                <strong id="clear-data-title">{t('清除全部本地数据？')}</strong>
                <p>{t('将删除保存的账号、密码、个人课表、空教室缓存、自定义日程设置、收藏和其它设置。此操作无法撤销。')} {t('已导入的好友课表也会删除。')} {t('个人活动也会删除。')}</p>
                <div>
                  <button ref={clearCancelButtonRef} type="button" className="secondary" onClick={() => setClearConfirmationOpen(false)} disabled={settingsSaving || !!loading}>
                    {t('取消')}
                  </button>
                  <button type="button" className="danger" onClick={clearAllLocalData} disabled={settingsSaving || !!loading}>
                    {loading === 'clear-local-data' ? <Loader2 className="spin" size={17} /> : <Trash2 size={17} />}
                    {t('确认清除')}
                  </button>
                </div>
              </div>
            ) : null}
          </section>
          </div>
        </section>
          ) : null}
        </section>
      </div>
      {activePage === 'calendar' && savedActivity && <aside className="desktop-update-notice activity-notice">
        <strong role="status">{t('已保存')} · {savedActivity.date}</strong>
        <button type="button" className="secondary" onClick={() => {
          activityFocus.current = savedActivity.id
          transitionCalendar(savedActivity.date, 'day')
          setSavedActivity(null)
        }}>{t('查看活动')}</button>
        <button type="button" className="secondary" onClick={() => setSavedActivity(null)} aria-label={t('关闭提示')}><X size={16}/></button>
      </aside>}
      {activityEditor && <ActivityEditor {...activityEditor} Dialog={CourseManagementDialog}
        onSubmit={storeActivity} onClose={() => setActivityEditor(null)} t={t} />}
      {calendarAgendaDialog ? (
        <div
          className="calendar-agenda-backdrop"
          onMouseDown={(event) => {
            if (event.button === 0 && event.target === event.currentTarget) setCalendarAgendaDialog(null)
          }}
        >
          <section
            className={`calendar-agenda-dialog ${calendarAgendaDialog.sourceView || 'day'}-agenda-dialog`}
            role="dialog"
            aria-modal="true"
            aria-labelledby="calendar-agenda-title"
          >
            <header>
              <div>
                <span>{agendaViewLabel(calendarAgendaDialog.sourceView, t)}</span>
                <h2 id="calendar-agenda-title">{formatUiCourseDate(calendarAgendaDialog.date, uiLanguage)}</h2>
              </div>
              <button type="button" onClick={() => setCalendarAgendaDialog(null)} aria-label={t('关闭全天日程')}><X size={19} /></button>
            </header>
            <div className="calendar-agenda-list">
              {(calendarAgendaDialog.entries || allDayEntriesFor(calendarAgendaDialog.date)).map((item) => {
                if (item.activity) return renderActivity(item)
                const content = (
                  <>
                    <strong>{item.label}</strong>
                    {item.subtitle ? <span>{item.subtitle}</span> : null}
                    {item.time ? <time>{item.time}</time> : null}
                  </>
                )
                if (item.course) return <button key={item.key} type="button" className={`course agenda-event-main${item.type === 'exam' ? ' exam' : ''}`}
                  {...pickProps(item, calendarAgendaDialog.date)}
                  onClick={() => { setCalendarAgendaDialog(null); openCourseDetails(item.course, calendarAgendaDialog.date) }}>
                  {content}
                </button>
                if (item.deadlineItem) {
                  return (
                    <article key={item.key} className={`${item.type} agenda-favorite-row`}>
                      {item.url ? (
                        <a {...pickProps(item, calendarAgendaDialog.date, false)} className="agenda-event-main" href={item.url} target="_blank" rel="noreferrer">{content}</a>
                      ) : <div {...pickProps(item, calendarAgendaDialog.date, true)} className="agenda-event-main">{content}</div>}
                      <button
                        type="button"
                        className={`deadline-favorite-button ${isFavoriteDeadline(item.deadlineItem) ? 'active' : ''}`}
                        aria-label={isFavoriteDeadline(item.deadlineItem) ? t('取消收藏') : t('收藏')}
                        aria-pressed={isFavoriteDeadline(item.deadlineItem)}
                        onClick={() => toggleFavoriteDeadline(item.deadlineItem)}
                      ><Star size={18} fill={isFavoriteDeadline(item.deadlineItem) ? 'currentColor' : 'none'} /></button>
                    </article>
                  )
                }
                if (item.assignmentItem) return <button {...pickProps(item, calendarAgendaDialog.date)} key={item.key} type="button" className={`${item.type} agenda-event-main`}
                  onClick={()=>{setCalendarAgendaDialog(null);setCalendarAssignmentDetail(item.assignmentItem)}}>{content}</button>
                return item.url ? (
                  <a key={item.key} href={item.url} target="_blank" rel="noreferrer" className={item.type}>{content}</a>
                ) : <article key={item.key} {...pickProps(item, calendarAgendaDialog.date, true)} className={item.type}>{content}</article>
              })}
            </div>
          </section>
        </div>
      ) : null}
      {calendarAssignmentDetail ? <CalendarAssignmentCourseDetail
        key={`assignment:${calendarAssignmentDetail.id}:${localDataClearRevision.current}:${assignmentCredentialRevisionRef.current}`}
        item={calendarAssignmentDetail} command={command} language={uiLanguage}
        courseDataOwner={courseDataOwner.current}
        hasAcademicAccount={!hasTauriRuntime() || settings.hasSavedPassword}
        onClose={()=>setCalendarAssignmentDetail(null)}/> : null}
      {selectedDeadlineGroup ? <CourseManagementDialog title={`${selectedDeadlineGroup.clock}${uiText(uiLanguage,'（北京时间）',' (Beijing time)')} · ${t('课程作业')}`} busy={false}
        onClose={()=>setCalendarDeadlineGroup(null)} t={t}>
        {selectedDeadlineGroup.items.slice(0,calendarDeadlineGroup.limit).map(point=><button {...pickProps(point, selectedDeadlineGroup.date)} key={point.key} type="button" className="query-action-button"
          onClick={()=>{setCalendarDeadlineGroup(null);setCalendarAssignmentDetail(point.assignmentItem)}}>
          {point.clock} · {point.label} · {point.assignmentItem.course_name||''} · {point.source==='qmplus'?'QMplus':'UCloud'}
        </button>)}
        {selectedDeadlineGroup.items.length>calendarDeadlineGroup.limit ? <button type="button" className="query-action-button"
          onClick={()=>setCalendarDeadlineGroup(value=>({...value,limit:value.limit+8}))}>{t('显示更多')} +{selectedDeadlineGroup.items.length-calendarDeadlineGroup.limit}</button> : null}
      </CourseManagementDialog> : null}
      {privacyPolicyOpen ? (
        <PrivacyPolicyDialog onClose={() => {
          setPrivacyPolicyOpen(false)
          privacyTriggerRef.current?.focus()
        }} />
      ) : null}
      {desktopUpdatesSupported && desktopUpdate.notice && !savedActivity ? (
        <aside className="desktop-update-notice">
          <strong role="status">{t('发现新版本')} {desktopUpdate.notice.version}</strong>
          <button type="button" className="secondary" onClick={() => {
            desktopUpdates.dismiss()
            if (desktopUpdateSettingsRef.current) {
              focusDesktopUpdateSettings(desktopUpdateSettingsRef.current)
            } else {
              desktopUpdateSettingsRequested.current = true
              setFavoriteManagerOpen(false)
              setActivePage('settings')
            }
          }}>{t('查看更新说明')}</button>
          <button type="button" className="secondary" onClick={() => desktopUpdates.dismiss()}>{t('关闭提示')}</button>
        </aside>
      ) : null}
      {newAssignmentCount>0 ? (
        <CourseManagementDialog title={uiFormat(uiLanguage,'发现 %1$d 项新作业',[newAssignmentCount])} busy={false} onClose={()=>courseDataOwner.current.dismissNewAssignments()} t={t}>
          <ul>{newAssignments.slice(0,8).map(item=><li key={`${item.source}:${item.course_id||''}:${item.id}`}>
            <strong>{item.title}</strong><p>{item.course_name} · {item.source==='qmplus'?'QMplus':'UCloud'}</p>
            <p>{assignmentTime(item.deadline)||uiText(uiLanguage,'未公布','Not announced')}</p>
          </li>)}</ul>
          {newAssignmentCount>newAssignments.length ? <p className="course-edit-note">… +{newAssignmentCount-newAssignments.length}</p> : null}
          <button type="button" className="query-action-button" onClick={()=>{
            courseDataOwner.current.dismissNewAssignments()
            setActivePage('courses')
          }}><BookOpen size={16}/>{t('课程')}</button>
        </CourseManagementDialog>
      ) : null}
      {picking.picker && <CourseManagementDialog title={formatUiCourseDate(picking.picker, uiLanguage)} busy={false}
        onClose={() => picking.setPicker(null)} closeLabel={t('完成')} t={t}>
        <div className="calendar-pick-nav">
          <button type="button" disabled={picking.picker <= '2000-01-01'} aria-label={formatUiCourseDate(addDays(picking.picker, -1), uiLanguage)} onClick={() => picking.setPicker(addDays(picking.picker, -1))}>‹</button>
          <span role="status">{pickedCount}</span>
          <button type="button" disabled={picking.picker >= '2099-12-31'} aria-label={formatUiCourseDate(addDays(picking.picker, 1), uiLanguage)} onClick={() => picking.setPicker(addDays(picking.picker, 1))}>›</button>
        </div>
        <div className="calendar-pick-list">
          {pickOptions.map(item => <button type="button" key={item.key} aria-pressed={picking.selected.has(item.key)}
            onClick={() => picking.toggle(item)}>
            <CheckCircle2 size={18} aria-hidden="true" />
            <span><small>{item.date !== picking.picker && item.date + ' · '}{item.allDay ? t('全天') : item.time || t('无时间')} · {t(item.type)}</small>{item.title}</span>
          </button>)}
          {!pickOptions.length && <p>{t('暂无日程')}</p>}
        </div>
        <button className="calendar-pick-confirm" type="button" onClick={previewPicked} disabled={!picking.enabled}>
          <Share2 size={16} aria-hidden="true"/>{t('分享所选')}
        </button>
      </CourseManagementDialog>}
      {sharingOpen && (sharingOpen === true || (sharingOpen.schedule === schedule && picking.enabled)) && <Suspense fallback={<div className="calendar-agenda-backdrop"><Loader2 className="spin"/></div>}>
        <ScheduleSharing picked={sharingOpen === true ? null : sharingOpen} schedule={schedule} library={sharedLibrary} onSave={storeShared}
          onClose={()=>setSharingOpen(false)} language={uiLanguage}/>
      </Suspense>}
      {sharedDetail && <CourseManagementDialog title={t('好友课表')}
        onClose={()=>setSharedDetail(null)} busy={false} t={t}>
        <div className="course-edit-summary">
          <h3>{sharedDetail.course.name}</h3>
          <p>{formatUiCourseDate(sharedDetail.date,uiLanguage)} · {courseTimeLabel(sharedDetail.course, slotMeta)}</p>
          <p>{[sharedDetail.course.teacher,sharedDetail.course.room].filter(Boolean).join(' · ')}</p>
        </div>
        <CoursePeriodDetails course={sharedDetail.course} slots={slotMeta} language={uiLanguage} />
      </CourseManagementDialog>}
      {courseEditDialog ? (
        <CourseEditDialog key={`${courseEditDialog.course.id}:${courseEditDialog.date}`}
          selection={courseEditDialog} busy={courseEditBusy} error={courseEditError}
          onClose={() => setCourseEditDialog(null)} onDelete={(scope) => updateCourseDeletion(null, scope)}
          t={t} language={uiLanguage} slotMeta={slotMeta} />
      ) : null}
      {courseRecoveryOpen ? (
        <CourseManagementDialog title={t('恢复课程')} busy={courseEditBusy} onClose={() => setCourseRecoveryOpen(false)} t={t}>
          <p className="course-edit-note">{schedule?.term_id || settings.termId}</p>
          {courseEditError ? <p className="course-edit-error" role="alert">{t(courseEditError)}</p> : null}
          <div className="course-recovery-list">
            {courseDeletions.filter((record) => record.term_id === (schedule?.term_id || settings.termId)).length ?
              courseDeletions.filter((record) => record.term_id === (schedule?.term_id || settings.termId)).map((record) => (
                <article key={record.id}>
                  <div>
                    <strong>{record.name}</strong>
                    <span>{record.teacher || t('教师未标注')}</span>
                    <small>{record.date ? `${record.date} · ${Number(record.start_slot) + 1}-${Number(record.end_slot) + 1}` : t('整门课程')}</small>
                  </div>
                  <button type="button" className="secondary" disabled={courseEditBusy} onClick={() => updateCourseDeletion(record)}>{t('恢复')}</button>
                </article>
              )) : <p className="course-edit-note">{t('本学期没有已删除课程。')}</p>}
          </div>
        </CourseManagementDialog>
      ) : null}
      <div className={`language-blur-overlay ${languageTransition.overlay.phase}`}
        data-phase={languageTransition.overlay.phase} data-target-locale={languageTransition.overlay.target || ''}
        aria-hidden={languageTransition.overlay.phase==='idle'}>
        {languageTransition.overlay.phase!=='idle'&&<div className="language-transition-status" role="status" aria-live="polite">
          {languageTransition.overlay.completed ? <LanguageCompletionMark key={languageTransition.overlay.revision}/> : <Loader2 size={30} className="spin" aria-hidden="true"/>}
          <strong>{languageTransition.overlay.completed ? t('完成') : 'Switching…'}</strong>
        </div>}
      </div>
    </main>
  )
}

export default App
