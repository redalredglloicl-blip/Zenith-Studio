#import "ZSTerminalHelpers.h"
#import <CommonCrypto/CommonDigest.h>
NSError *ZSTerminalError(NSInteger code, NSString *message){return [NSError errorWithDomain:@"com.zenith.studio.terminal" code:code userInfo:@{NSLocalizedDescriptionKey:message?:@"حدث خطأ"}];}
NSString *ZSTerminalDigest(NSData *data){unsigned char d[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,d);NSMutableString *s=[NSMutableString stringWithCapacity:64];for(int i=0;i<CC_SHA256_DIGEST_LENGTH;i++)[s appendFormat:@"%02x",d[i]];return s;}
NSString *ZSTerminalSafePath(NSString *root, NSString *relative, BOOL allowRoot, NSError **error){
 NSString *base=[root stringByStandardizingPath].stringByResolvingSymlinksInPath;
 NSString *rel=relative?:@""; if([rel hasPrefix:@"/"]) rel=[rel substringFromIndex:1];
 NSString *path=[[base stringByAppendingPathComponent:rel] stringByStandardizingPath];
 NSString *resolved=path.stringByResolvingSymlinksInPath;
 BOOL inside=[resolved isEqualToString:base]||[resolved hasPrefix:[base stringByAppendingString:@"/"]];
 if(!inside||(!allowRoot&&[resolved isEqualToString:base])){if(error)*error=ZSTerminalError(1,@"مسار غير صالح");return nil;}
 return path;}
