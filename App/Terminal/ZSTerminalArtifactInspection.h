#import <Foundation/Foundation.h>
// Bounded, read-only parsing. Never extracts files or executes package scripts.
NSDictionary *ZSTerminalInspectArtifact(NSData *data, NSString *name, NSError **error);
