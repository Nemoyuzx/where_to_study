import test from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {transformSync} from 'esbuild'

const read=name=>readFileSync(new URL('../entry/src/main/ets/'+name+'.ets',import.meta.url),'utf8').replaceAll('\r','')
const root=read('view/RootView')
const planner=read('view/PlannerView')
const services=read('view/CampusServicesView')
const device=read('common/DeviceState')
const load=(source,name)=>new Function(transformSync(source,{loader:'ts',target:'es2022'}).code+'\nreturn '+name)()
const bar=load(device.slice(device.indexOf('export class PhoneNavigationLayout')).replace('export ',''),'PhoneNavigationLayout')

test('short phones reserve real space for five independent targets in portrait and landscape',()=>{
  for (const [w,h] of [[320,569],[360,800],[390,844],[412,937],[430,932]]) {
    assert.equal(bar.useRail(w,h),false)
    const width=bar.barWidth(w)
    assert.ok((width-28)/5>=48 && width<=w-24)
    assert.equal(bar.useRail(h,w),true)
    const available=w-28-30
    const height=bar.railItemHeight(available)
    assert.ok(height*5+24<=available && height>=44)
  }
  assert.equal(bar.useRail(900,730),false)
  assert.equal(bar.useRail(360,225),false)
  assert.match(root,/tabLayout\(\) \{\s+Column\(\) \{[\s\S]*?\.layoutWeight\(1\)\s+if \(this\.phoneBarVisible\(\)\)/)
  assert.match(root,/\.id\('phone_navigation_rail'\)[\s\S]*?this\.railHeight = Number\(area\.height\)/)
  assert.match(root,/return !this\.keyboardVisible && AppSectionInfo\.showsPhoneNavigation/)
  assert.equal((root.match(/CalendarSectionView\(\{ session: this\.calendarSession/g)||[]).length,2)
})

test('system back dismisses the frontmost nested view, then lets the OS handle the root',()=>{
  const method=root.slice(root.indexOf('  private consumeBack()'),root.indexOf('  aboutToAppear()'))
  const Owner=load("const AppSection={courses:'courses'};class Owner {"+method+"}",'Owner')
  const owner=new Owner()
  owner.settingsSession={showingLanguagePicker:true,showingPrivacyPolicy:false}
  owner.qmPlusSession={loginPresented:false}
  owner.currentSection='courses'
  owner.courseSession={selectedCourseSource:'demo',closeCourse(){this.selectedCourseSource=''}}
  owner.setSettingsPrivacyPolicyVisible=value=>{owner.settingsSession.showingPrivacyPolicy=value}
  assert.equal(owner.consumeBack(),true)
  assert.equal(owner.settingsSession.showingLanguagePicker,false)
  assert.equal(owner.courseSession.selectedCourseSource,'demo')
  assert.equal(owner.consumeBack(),true)
  owner.settingsSession.showingPrivacyPolicy=true
  assert.equal(owner.consumeBack(),true)
  assert.equal(owner.settingsSession.showingPrivacyPolicy,false)
  assert.equal(owner.consumeBack(),false)
  assert.match(read('pages/Index'),/onBackPress\(\): boolean[\s\S]*?this\.backHandler\.action/)
})

test('forecast cards, course actions and counts all use the query day and a single filter projection',()=>{
  assert.match(planner,/coursesOn\(this\.model\.classroomQueryDate\(\)\)/)
  assert.match(planner,/CourseRemovalButton\(\{ course: course, date: this\.model\.classroomQueryDate\(\)/)
  assert.match(planner,/this\.model\.classroomDateOptions\(\)\.length > 1/)
  assert.match(planner,/get selectedPeriodText\(\)[\s\S]+Text\(this\.selectedPeriodText\)/)
  assert.match(planner,/this\.summaryItem\('匹配教室', this\.model\.classroomResultsAvailable\(\) \? this\.visibleRooms\.length : null\)/)
  assert.match(services,/@Computed\s+get scopedEntries/)
  assert.match(services,/@Computed\s+get results/)
  assert.match(services,/StrictDates\.addDays\(today, 6\)/)
  assert.match(services,/\.id\('services\.search'\)[\s\S]*?\.onSubmit\(.*clearFocus\(\)/)
})
