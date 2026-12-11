#import <Foundation/Foundation.h>
// These are on-disk declared metadata checks, not a signature/trust verifier.
NSDictionary *ZSTerminalDirectorySigningChecks(NSString *bundleID, NSDictionary *entitlements, NSDictionary *profile);
NSDictionary *ZSTerminalDirectoryPickerDiagnostics(void);

// Returns nil when metadata is unavailable or no definite mismatch was found.
FOUNDATION_EXPORT NSString *ZSTerminalDirectorySigningWarning(NSDictionary *checks);
