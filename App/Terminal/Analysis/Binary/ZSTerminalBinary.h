#import <Foundation/Foundation.h>
NSDictionary *ZSTerminalBinaryStage(NSData *data,NSString *name,NSError **error);
NSArray<NSDictionary *> *ZSTerminalBinarySchemas(void);
NSArray<NSDictionary *> *ZSTerminalObfuscationSchemas(void) __attribute__((weak_import));
NSDictionary *ZSTerminalBinaryExecute(NSString *identifier,NSDictionary *arguments,NSError **error);
NSDictionary *ZSTerminalBinaryParse(NSData *data,NSDictionary *arguments,NSError **error);

NSSet *ZSTerminalBinarySelectedIDs(NSDictionary *references);

/// Returns only a hash-validated selected staging file; caller must copy, never mutate.
FOUNDATION_EXPORT NSURL *ZSTerminalBinaryInputURL(NSString *identifier,NSError **error);

// Verified, decrypted ARM64/arm64e thin copy; never forwards an ambiguous FAT image.
FOUNDATION_EXPORT NSURL *ZSTerminalBinarySliceURL(NSString *identifier,NSUInteger slice,NSError **error);
