#import <Foundation/Foundation.h>
NSDictionary *ZSTerminalClassDumpStage(NSURL *url,NSError **error);
NSDictionary *ZSTerminalClassDumpExecute(NSString *inputID,NSProgress *cancel,void(^progress)(double,NSString *),NSError **error);
NSURL *ZSTerminalClassDumpExportURL(NSString *jobID);
