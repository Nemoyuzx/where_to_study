import SwiftUI
import UIKit

final class MobileAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _: UIApplication,
        didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        DailyCourseNotificationCenterConfiguration.installForegroundDelegate()
        IOSBackgroundCourseSyncCoordinator.shared.registerBackgroundTask()
        return true
    }
}

@main
struct WhereToStudyiOSApp: App {
    @UIApplicationDelegateAdaptor(MobileAppDelegate.self) private var appDelegate
    @StateObject private var privacyConsent = PrivacyConsentState(
        bypassesConsent: AppLaunchConfiguration.bypassesPrivacyConsent,
        resetsConsent: AppLaunchConfiguration.forcesPrivacyConsent
    )

    var body: some Scene {
        WindowGroup {
            Group {
                if privacyConsent.hasAccepted {
                    ConsentedApplicationRoot()
                } else {
                    PrivacyConsentGate(state: privacyConsent)
                        .environment(
                            \.locale,
                            AppLaunchConfiguration.privacyConsentLanguage.locale
                        )
                        .environment(\.layoutDirection, AppLaunchConfiguration.privacyConsentLanguage.isRightToLeft ? .rightToLeft : .leftToRight)
                }
            }
        }
    }
}

@MainActor
private struct ConsentedApplicationRoot: View {
    @StateObject private var model: AppModel

    init() {
        _model = StateObject(wrappedValue: AppLaunchConfiguration.makeModel())
    }

    var body: some View {
        Group {
            #if DEBUG
            if AppLaunchConfiguration.usesQMplusToolbarFixture, model.isSampleMode {
                QMplusToolbarUITestFixture(language: model.appLanguage)
            } else {
                RootView()
            }
            #else
            RootView()
            #endif
        }
            .environmentObject(model)
            .environmentObject(model.navigation)
            .environment(\.locale, model.appLanguage.locale)
            .environment(\.layoutDirection, model.appLanguage.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}
