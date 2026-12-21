// ohosTest 测试聚合入口。
import primaryNavigationSmokeTest from './PrimaryNavigationSmoke.test';
import credentialStoreDeviceTest from './CredentialStoreDevice.test';
import sjdNetworkDeviceTest from './SjdNetworkDevice.test';
import jsonFileDeviceTest from './JsonFileDevice.test';
import widgetSyncDeviceTest from './WidgetSyncDevice.test';
import settingsPresentationDeviceTest from './SettingsPresentationDevice.test';
import scheduleSharingPresentationDeviceTest from './ScheduleSharingPresentationDevice.test';
import scheduleShareTransportDeviceTest from './ScheduleShareTransportDevice.test';
import calendarSelectionDeviceTest from './CalendarSelectionDevice.test';
import classroomDateStripDeviceTest from './ClassroomDateStripDevice.test';

export default function testsuite() {
  primaryNavigationSmokeTest();
  credentialStoreDeviceTest();
  sjdNetworkDeviceTest();
  jsonFileDeviceTest();
  widgetSyncDeviceTest();
  settingsPresentationDeviceTest();
  scheduleSharingPresentationDeviceTest();
  scheduleShareTransportDeviceTest();
  calendarSelectionDeviceTest();
  classroomDateStripDeviceTest();
}
