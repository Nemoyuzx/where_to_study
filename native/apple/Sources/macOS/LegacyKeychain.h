#ifndef WTS_LEGACY_KEYCHAIN_H
#define WTS_LEGACY_KEYCHAIN_H
#include <Security/Security.h>

// The existing login Keychain item uses file-based ACLs. Per-query LAContext
// options target the Data Protection keychain. Keep the legacy API local to
// this synchronous call, with the process-wide interaction lock held in Swift.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static inline OSStatus WTSCopyWithoutInteraction(CFDictionaryRef _Nonnull query,
                                                CFTypeRef _Nullable * _Nonnull CF_RETURNS_RETAINED result) {
    Boolean previous = false;
    OSStatus status = SecKeychainGetUserInteractionAllowed(&previous);
    if (status != errSecSuccess) return status;
    if (!previous) return SecItemCopyMatching(query, result);
    status = SecKeychainSetUserInteractionAllowed(false);
    if (status != errSecSuccess) return status;
    status = SecItemCopyMatching(query, result);
    OSStatus restored = SecKeychainSetUserInteractionAllowed(previous);
    return restored == errSecSuccess ? status : restored;
}
#pragma clang diagnostic pop
#endif
