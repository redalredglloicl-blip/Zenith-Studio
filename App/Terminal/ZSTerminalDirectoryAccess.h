#import <Foundation/Foundation.h>

NSDictionary *ZSTerminalAuthorizeDirectory(NSURL *url, NSString *source, NSError **error);
BOOL ZSTerminalRevokeDirectory(NSDictionary *entry, NSError **error);
NSDictionary *ZSTerminalReadDirectoryReference(NSDictionary *entry, NSDictionary *arguments, NSError **error);
NSURL *ZSTerminalDirectoryBrowserURL(NSDictionary *entry, NSError **error);
NSDictionary *ZSTerminalDirectoryGuestSnapshot(NSDictionary *entry, NSString *relative, BOOL payload, NSError **error);
