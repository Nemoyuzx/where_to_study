import { describe, it, expect } from '@ohos/hypium';
import {
  AppLanguage, AppLanguageInfo, AppLocalization
} from '../main/ets/common/AppLocalization';
import { AppMeta } from '../main/ets/common/AppMeta';
import { AppLocalizationCatalog } from '../main/ets/common/AppLocalizationCatalog';

export default function appLocalizationTest() {
  describe('AppLocalizationTest', () => {
    it('classroom_past_period_filter_has_a_label_for_every_language', 0, () => {
      const key: string = '排除已过节次';
      expect(AppLocalization.text(key, AppLanguage.english, 'en-US')).assertEqual('Skip past periods');
      for (const language of AppLanguageInfo.all) {
        if (language === AppLanguage.system || language === AppLanguage.simplifiedChinese ||
          language === AppLanguage.english) { continue; }
        expect((AppLocalizationCatalog.text(key, language) ?? '').length > 0).assertTrue();
      }
    });
    it('campus_service_and_classroom_forecast_labels_are_available_for_every_language', 0, () => {
      const keys: string[] = ['服务时间', '查询日期', '搜索地点', '仅看开放',
        '按常规时段估算，以现场和学校通知为准。', '开放中', '未开放', '待确认', '常规时段', '仅供参考',
        '暂无匹配地点', '服务时间暂不可用', '食堂', '商铺', '体育场馆', '生活场馆', '其它日期空教室',
        '空教室预测', '推测', '真实数据', '暂无预测数据', '空教室预测暂不可用',
        '法定节假日不提供预测', '空闲', '占用', '未知', '教室全天安排', '仅工作日', '查看官网', '明天'];
      for (const key of keys) {
        expect(AppLocalization.text(key, AppLanguage.english, 'en-US') !== key).assertTrue();
        for (const language of AppLanguageInfo.all) {
          if (language === AppLanguage.system || language === AppLanguage.simplifiedChinese ||
            language === AppLanguage.english) { continue; }
          expect((AppLocalizationCatalog.text(key, language) ?? '').length > 0).assertTrue();
        }
      }
      expect(AppLocalization.text('未提交', AppLanguage.english, 'en-US')).assertEqual('Not submitted');
      expect(AppLocalization.text('课间', AppLanguage.english, 'en-US')).assertEqual('Break');
      expect(AppLocalization.text('推测', AppLanguage.english, 'en-US')).assertEqual('Estimated');
      expect(AppLocalization.text('真实数据', AppLanguage.english, 'en-US')).assertEqual('Observed');
    });
    it('system_language_resolves_to_supported_language', 0, () => {
      expect(AppLanguageInfo.all.length).assertEqual(14);
      expect(AppLanguageInfo.resolved(AppLanguage.system, 'zh-Hans-CN'))
        .assertEqual(AppLanguage.simplifiedChinese);
      expect(AppLanguageInfo.resolved(AppLanguage.system, 'zh-Hant-HK'))
        .assertEqual(AppLanguage.traditionalChinese);
      expect(AppLanguageInfo.resolved(AppLanguage.system, 'zh-TW'))
        .assertEqual(AppLanguage.traditionalChinese);
      expect(AppLanguageInfo.resolved(AppLanguage.system, 'en-US'))
        .assertEqual(AppLanguage.english);
      expect(AppLanguageInfo.resolved(AppLanguage.system, 'ja-JP'))
        .assertEqual(AppLanguage.japanese);
      expect(AppLanguageInfo.resolved(AppLanguage.system, 'ar-SA'))
        .assertEqual(AppLanguage.arabic);
      expect(AppLanguageInfo.resolved(AppLanguage.system, 'pt-BR'))
        .assertEqual(AppLanguage.portuguese);
      expect(AppLanguageInfo.resolved(AppLanguage.system, 'vi_VN'))
        .assertEqual(AppLanguage.vietnamese);
      expect(AppLanguageInfo.resolved(AppLanguage.system, 'zz-ZZ'))
        .assertEqual(AppLanguage.english);
      expect(AppLanguageInfo.normalize('zh-Hant')).assertEqual(AppLanguage.traditionalChinese);
      expect(AppLanguageInfo.normalize('ar')).assertEqual(AppLanguage.arabic);
      expect(AppLanguageInfo.normalize('unsupported')).assertEqual(AppLanguage.system);
      expect(AppLanguageInfo.isRightToLeft(AppLanguage.arabic)).assertTrue();
      expect(AppLanguageInfo.isRightToLeft(AppLanguage.english)).assertFalse();
      expect(AppLanguageInfo.resolved(AppLanguage.simplifiedChinese, 'en-US'))
        .assertEqual(AppLanguage.simplifiedChinese);
      expect(AppLanguageInfo.label(AppLanguage.simplifiedChinese, AppLanguage.english))
        .assertEqual('简体中文');
      expect(AppLanguageInfo.label(AppLanguage.english, AppLanguage.english))
        .assertEqual('English');
      expect(AppLanguageInfo.label(AppLanguage.traditionalChinese, AppLanguage.english))
        .assertEqual('繁體中文');
      expect(AppLanguageInfo.label(AppLanguage.arabic, AppLanguage.arabic))
        .assertEqual('العربية');
    });

    it('static_ui_translates_but_api_content_stays_verbatim', 0, () => {
      expect(AppLocalization.text('教学日历', AppLanguage.english, 'zh-Hans'))
        .assertEqual('Calendar');
      expect(AppLocalization.text('教学日历', AppLanguage.traditionalChinese, 'zh-Hans'))
        .assertEqual('教學日曆');
      expect(AppLocalization.text('ICPC Asia Regional 2026', AppLanguage.english, 'en-US'))
        .assertEqual('ICPC Asia Regional 2026');
      expect(AppLocalization.text('教学日历', AppLanguage.simplifiedChinese, 'en-US'))
        .assertEqual('教学日历');
      expect(AppLocalization.text('打开教学云平台', AppLanguage.english, 'zh-Hans'))
        .assertEqual('Open Teaching Cloud Platform');
      expect(AppLocalization.text('打开教学云平台', AppLanguage.simplifiedChinese, 'en-US'))
        .assertEqual('打开教学云平台');
      expect(AppLocalization.text('班车数据格式不正确。', AppLanguage.english, 'en-US'))
        .assertEqual('The shuttle data format is invalid.');
      expect(AppLocalization.text('班车服务返回 HTTP 503。', AppLanguage.english, 'en-US'))
        .assertEqual('The shuttle service returned HTTP 503.');
      expect(AppLocalization.text('系统安全存储不可用，账号密码未能保存，请稍后重试。',
        AppLanguage.english, 'en-US'))
        .assertEqual('Secure storage is unavailable. Your account and password were not saved. Try again later.');
      expect(AppLocalization.text(AppMeta.appFilingLabel, AppLanguage.english, 'en-US'))
        .assertEqual('App filing: 琼ICP备2026012322号-2A');
      expect(AppLocalization.text(AppMeta.appFilingLabel, AppLanguage.simplifiedChinese, 'en-US'))
        .assertEqual('APP 备案：琼ICP备2026012322号-2A');
      expect(AppLocalization.text('阅读完整隐私政策', AppLanguage.english, 'en-US'))
        .assertEqual('Read the Full Privacy Policy');
      expect(AppLocalization.text('同意并继续', AppLanguage.english, 'en-US'))
        .assertEqual('Accept and Continue');
      expect(AppMeta.appFilingURL).assertEqual('https://beian.miit.gov.cn/');
      expect(AppLocalization.text('系统安全存储操作失败（24000002）。',
        AppLanguage.english, 'en-US'))
        .assertEqual('Secure storage failed (24000002).');
      expect(AppLocalization.text(
        '安全连接校验失败（网络错误 2300060），请关闭网络代理、完成校园网认证或切换网络后重试。',
        AppLanguage.english, 'en-US'))
        .assertEqual('Secure connection validation failed (network error 2300060). Disable the network proxy, ' +
          'complete campus-network sign-in, or switch networks.');
      expect(AppLocalization.text(
        '域名解析失败（网络错误 2300006），请检查 DNS、代理或校园网认证后重试。',
        AppLanguage.english, 'en-US'))
        .assertEqual('DNS resolution failed (network error 2300006). Check DNS, proxy, or ' +
          'campus-network sign-in and try again.');
    });

    it('dynamic_static_labels_use_english_patterns', 0, () => {
      expect(AppLocalization.text('1 门课', AppLanguage.english, 'en-US'))
        .assertEqual('1 course');
      expect(AppLocalization.text('3 门课', AppLanguage.english, 'en-US'))
        .assertEqual('3 courses');
      expect(AppLocalization.text('第 4 节', AppLanguage.english, 'en-US'))
        .assertEqual('Period 4');
      expect(AppLocalization.text('无课', AppLanguage.english, 'en-US'))
        .assertEqual('No courses');
      expect(AppLocalization.text('视图', AppLanguage.english, 'en-US'))
        .assertEqual('View');
      expect(AppLocalization.text('教学云平台密码', AppLanguage.english, 'en-US'))
        .assertEqual('Teaching Cloud password');
      expect(AppLocalization.text('独立密码已安全保存，留空保持不变', AppLanguage.english, 'en-US'))
        .assertEqual('Separate password is securely saved; leave blank to keep it');
      expect(AppLocalization.text('仅删除本次', AppLanguage.english, 'en-US'))
        .assertEqual('Delete this occurrence');
      expect(AppLocalization.text('删除本学期整门课程', AppLanguage.english, 'en-US'))
        .assertEqual('Delete this course for the semester');
      expect(AppLocalization.text('已删除课程', AppLanguage.simplifiedChinese, 'en-US'))
        .assertEqual('已删除课程');
    });
  });
}
