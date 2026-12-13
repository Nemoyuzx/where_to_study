import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

function view(name) {
  return readFileSync(new URL(`../entry/src/main/ets/view/${name}.ets`, import.meta.url), 'utf8');
}

function between(source, start, end) {
  const left = source.indexOf(start);
  const right = source.indexOf(end, left + start.length);
  assert.ok(left >= 0 && right > left, `Missing ${start} or ${end}`);
  return source.slice(left, right);
}

const settings = view('SettingsView');

test('the settings scroll keeps its side gutters and accepts the active navigation inset', () => {
  const settingsScroll = between(settings, '  settingsContent() {', '  settingsTitle() {');
  assert.match(settings, /@Param phoneContentBottomInset: number = -1/);
  assert.match(settingsScroll, /Scroll\(this\.settingsScroller\)/);
  assert.match(settingsScroll, /left: 20,\s*right: 20/);
  assert.match(settingsScroll, /bottom: Math\.max\(28, this\.phoneContentBottomInset >= 0 \? this\.phoneContentBottomInset :\s*this\.isCompact\(\) \? PhoneNavigationLayout\.minimumContentBottomInsetVp : 0\)/);
});

test('the campus segments and deadline filters wrap without shrinking their marker or switch', () => {
  const segments = between(settings, '  segmentedOptions(', '  languageSurface() {');
  assert.match(segments, /Flex\(\{ alignItems: ItemAlign\.Stretch \}\)/);
  assert.match(segments, /\.flexBasis\(0\)\s*\.flexGrow\(1\)\s*\.constraintSize\(\{ minHeight: ControlMetrics\.height \}\)/);
  assert.doesNotMatch(segments, /\.(?:maxLines|height)\(/);

  const features = between(settings, '  featureToggle(', '  preClassReminderSettings() {');
  assert.match(features, /Text\(this\.model\.text\(label\)\)[\s\S]*?\.flexShrink\(1\)/);
  assert.match(features, /Column\(\)[\s\S]*?\.width\(8\)[\s\S]*?\.flexShrink\(0\)/);
  assert.match(features, /\.layoutWeight\(1\)[\s\S]*?Toggle\([\s\S]*?\.width\(48\)/);
});

test('QMplus credential captions remain visible while editing and the collapsed form releases focus', () => {
  const credentials = between(settings, '  qmPlusConnectionSurface() {', '  accountSurface() {');
  const caption = between(settings, '  labeledField(', '  field(');
  assert.match(credentials, /this\.labeledField\('QMplus Microsoft 登录邮箱', [^,]+, InputType\.Normal,/);
  assert.match(credentials, /this\.labeledField\('QMplus 密码（仅在本机安全保存）', [^,]+, InputType\.Password,/);
  assert.match(caption, /Text\(this\.model\.text\(label\)\)[\s\S]*?\.width\('100%'\)/);
  assert.doesNotMatch(caption, /\.(?:height|maxLines)\(/);
  assert.match(settings, /TextInput\(\{ placeholder: showsLabel \? '' : this\.model\.text\(placeholder\), text: value \}\)\s*\.id\(accessibilityID\)\s*\.accessibilityText\(this\.model\.text\(placeholder\)\)/);
  assert.match(credentials, /if \(this\.session\.qmplusDetailsExpanded\) \{\s*this\.getUIContext\(\)\.getFocusController\(\)\.clearFocus\(\);/);
  assert.match(credentials, /\.enabled\(this\.session\.qmplusDetailsExpanded\)/);
});

test('long QMplus actions and reminder edits retain their labels on narrow cards', () => {
  for (const [label, id] of [
    ['安全保存 QMplus 登录资料', 'settings.qmplus.save-login'],
    ['删除已保存的 QMplus 登录资料', 'settings.qmplus.delete-login']
  ]) {
    const action = between(settings, `Button(this.model.text('${label}'))`, `.id('${id}')`);
    assert.match(action, /\.constraintSize\(\{ minHeight: ControlMetrics\.height \}\)/);
    assert.match(action, /\.labelStyle\(\{ maxLines: [2-9] \}\)/);
    assert.doesNotMatch(action, /\.height\(/);
  }

  const editor = between(settings, ".id('settings_pre_class_notification_edit')", '.onClick(');
  assert.match(editor, /maxWidth: '55%'/);
  assert.match(editor, /\.labelStyle\(\{ maxLines: [2-9] \}\)/);
  const save = between(settings, ".id('settings_pre_class_notification_save')", '.onClick(');
  assert.match(save, /\.layoutWeight\(1\)/);
  assert.doesNotMatch(save, /\.height\(/);
});

test('short QMplus login windows limit the native message scroller and size Web independently', () => {
  const login = view('QMPlusConnectionView').split('  build() {').at(-1);
  const messages = between(login, '      Scroll() {', "      .id('qmplus.login.messages')");
  const web = between(login, "      Web({ src: 'about:blank'", ".id('qmplus.official.web')");
  assert.match(messages, /\.constraintSize\(\{ maxHeight: '25%' \}\)/);
  assert.match(messages, /\.scrollBar\(BarState\.On\)/);
  assert.doesNotMatch(messages, /\bWeb\(/);
  assert.match(web, /\.layoutWeight\(1\)/);
  assert.match(login, /\.id\('qmplus\.login\.close'\)[\s\S]*?\.clearFocus\(\);\s*this\.close\(\);/);
});

test('settings detail panels keep their scrolling body and expandable labels', () => {
  const colors = view('ColorThemeSettingsCard');
  const presets = between(colors, 'ForEach(this.allPresets()', "this.colorField('主色'");
  assert.match(presets, /\.constraintSize\(\{ minHeight: ControlMetrics\.height \}\)/);
  assert.doesNotMatch(presets, /\.(?:height|maxLines)\(/);

  const favorites = between(settings, '  favoriteManagerView() {', '  favoriteDeadlineRow(');
  assert.match(favorites, /List\([\s\S]*?ListItem\([\s\S]*?暂无收藏日程/);
  assert.match(favorites, /\.layoutWeight\(1\)/);

  const language = view('LanguagePickerView');
  assert.match(language, /Scroll\(\)[\s\S]*?\.layoutWeight\(1\)/);
  assert.doesNotMatch(language, /\.maxLines\(/);

  const policy = view('PrivacyPolicyView');
  const github = between(policy, 'Full policy on GitHub', '.onClick(');
  assert.match(github, /\.constraintSize\(\{ minHeight: 36 \}\)/);
  assert.doesNotMatch(github, /\.height\(/);
});
