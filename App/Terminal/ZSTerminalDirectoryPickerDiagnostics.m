#import "ZSTerminalDirectoryPickerDiagnostics.h"
#import "../Incoming/TFShareGroups.h"
static NSString *String(id value){return [value isKindOfClass:NSString.class]?value:@"";}
static BOOL Allows(NSString *pattern,NSString *identifier){
 if(!pattern.length||!identifier.length)return NO;
 if([pattern isEqual:identifier])return YES;
 if(![pattern hasSuffix:@".*"])return NO;
 NSString *prefix=[pattern substringToIndex:pattern.length-1];
 return ![prefix containsString:@"*"]&&[identifier hasPrefix:prefix]&&identifier.length>prefix.length;
}
NSDictionary *ZSTerminalDirectorySigningChecks(NSString *bundleID,NSDictionary *e,NSDictionary *profile){
 NSString *appid=String(e[@"application-identifier"]),*team=String(e[@"com.apple.developer.team-identifier"]);
 NSDictionary *rights=[profile[@"Entitlements"] isKindOfClass:NSDictionary.class]?profile[@"Entitlements"]:@{};
 NSString *allowed=String(rights[@"application-identifier"]);
 NSString *prefix=nil;
 id prefixes=profile[@"ApplicationIdentifierPrefix"];
 if([prefixes isKindOfClass:NSArray.class])for(id value in prefixes){NSString *candidate=String(value);if(candidate.length&&[allowed hasPrefix:[candidate stringByAppendingString:@"."]]){prefix=candidate;break;}}
 // Application-ID prefixes have no dots. Do not assume they equal Team ID.
 NSRange dot=[allowed rangeOfString:@"."];
 if(!prefix.length&&dot.location!=NSNotFound&&dot.location>0)prefix=[allowed substringToIndex:dot.location];
 NSString *profileBundle=prefix.length?[allowed substringFromIndex:prefix.length+1]:@"";
 BOOL supported=profileBundle.length&&(![profileBundle containsString:@"*"]||[profileBundle isEqual:@"*"]||([profileBundle hasSuffix:@".*"]&&[[profileBundle componentsSeparatedByString:@"*"] count]==2));
 id profileMatches=(supported&&bundleID.length)?@(Allows(allowed,[NSString stringWithFormat:@"%@.%@",prefix,bundleID])):NSNull.null;
 // Missing XML data can mean DER-only entitlements. Treat it as unknown,
 // not proof that the effective entitlement is absent.
 BOOL decoded=e.count>0;NSString *suffix=[@"." stringByAppendingString:bundleID?:@""];
 NSMutableDictionary *r=[@{
  @"signedEntitlementsMetadata":decoded?@"decoded_xml":@"unavailable_or_der_only",
  @"applicationIdentifierPresent":decoded?@(appid.length>0):NSNull.null,
  @"applicationIdentifierMatchesBundleID":appid.length&&bundleID.length?@([appid hasSuffix:suffix]&&appid.length>suffix.length):NSNull.null,
  @"teamMatchesApplicationIdentifier":team.length&&appid.length?@([appid hasPrefix:[team stringByAppendingString:@"."]]):NSNull.null,
  @"profileMetadataAvailable":@(rights.count>0),
  @"profileAllowsSignedApplicationIdentifier":allowed.length&&appid.length?@(Allows(allowed,appid)):NSNull.null,
  @"note":@"يتم التحقق فقط من علاقة الهوية التي أعلنتها حزمة التثبيت، ولم يتم التحقق من ثقة التوقيع، ولا تتضمن الشهادات أو المفاتيح أو معرفات الأجهزة أو الإشارات المرجعية. null يعني أنه لا يمكن تحديده."
 } mutableCopy];
 r[@"bundleID"]=bundleID?:@"";
 r[@"profileMatchesBundleID"]=profileMatches;
 r[@"profileBundleIdentifier"]=profileBundle;
 r[@"suggestedBundleIdentifier"]=(supported&&![profileBundle containsString:@"*"])?profileBundle:@"";
 r[@"signedApplicationIdentifier"]=appid;
 r[@"profileApplicationIdentifier"]=allowed;
 BOOL mismatch=[profileMatches isEqual:@NO]||[r[@"applicationIdentifierMatchesBundleID"] isEqual:@NO]||[r[@"profileAllowsSignedApplicationIdentifier"] isEqual:@NO];
 r[@"identityStatus"]=mismatch?@"mismatch":(appid.length&&allowed.length?@"metadata_consistent":@"unknown");
 r[@"signingAdvice"]=mismatch?@"عند إعادة التوقيع، يجب أن يتطابق معرف حزمة التطبيق الرئيسي ومعرف التطبيق وتفويض ملف الوصف؛ تحتاج ملحقات المشاركة/Smart Island أيضًا إلى ملفات الوصف المطابقة الخاصة بها. تعطى الأولوية للاحتفاظ بمعرف الحزمة الأصلي. سيؤدي تغيير معرف الحزمة إلى إنشاء صندوق حماية جديد، يرجى نسخه احتياطيًا أولاً؛ لا يمكن أن يحل توفر مجموعة التطبيقات محل التحقق من الهوية. هذا الاستثناء وحده لا يثبت السبب الجذري لفشل اختيار الدليل.":@"يتم التحقق هنا فقط من بيانات تعريف التوقيع؛ قد تكون بادئة معرف التطبيق مختلفة عن معرف الفريق، ويجب أن يكون ملف الوصف هو السائد.";
 return r;
}
NSString *ZSTerminalDirectorySigningWarning(NSDictionary *checks){
 BOOL mismatch=[checks[@"profileMatchesBundleID"] isEqual:@NO]||[checks[@"applicationIdentifierMatchesBundleID"] isEqual:@NO]||[checks[@"profileAllowsSignedApplicationIdentifier"] isEqual:@NO];
 if(!mismatch)return nil;
 NSString *bundle=String(checks[@"bundleID"]),*suggested=String(checks[@"suggestedBundleIdentifier"]);
 NSMutableString *message=[NSMutableString stringWithFormat:@"تم اكتشاف أن معرف حزمة البرنامج الحالي غير متوافق مع معرف التطبيق الخاص بالتوقيع أو ملف الوصف، مما قد يتسبب في قيام مجلد النظام بالنقر فوق \"فتح\" ليصبح غير مستجيب. \n\n معرف الحزمة الحالي: %@",bundle.length?bundle:@"لا تقرأ"];
 if(suggested.length)[message appendFormat:@"معرف الحزمة المطابق لملف وصف \n: %@\n\n يرجى تغيير معرف الحزمة الخاص بالبرنامج إلى %@ في البرنامج الموقع ثم إعادة التوقيع عليه وتثبيته بدون بادئة معرف التطبيق السابقة.",suggested,suggested];
 else [message appendString:@"\n\n يرجى السماح لبرنامج التوقيع بمزامنة معرف حزمة البرنامج ومعرف تطبيق التوقيع ونطاق الترخيص لملف الوصف. لا يلزم تغيير ملفات وصف أحرف البدل إلى ملفات * ."];
 [message appendString:@"يجب أيضًا أن تتطابق مشاركة \n\n وتوسيع Smart Island. قد يصبح تغيير معرف الحزمة تطبيقًا جديدًا، يرجى عمل نسخة احتياطية للمشروع والجلسة أولاً."];
 return message;
}
static NSData *BoundedFile(NSString *path,uint64_t limit){
 if(!path.length)return nil;NSDictionary *a=[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
 if(![a[NSFileType] isEqual:NSFileTypeRegular]||[a[NSFileSize] unsignedLongLongValue]>limit)return nil;
 return [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
}
static NSDictionary *ProfileMetadata(NSData *data){
 if(!data.length)return @{};
 // Extract only the plist carried in the CMS envelope. This deliberately does
 // not claim to validate the CMS signature or provisioning trust.
 NSData *start=[@"<plist" dataUsingEncoding:NSUTF8StringEncoding],*end=[@"</plist>" dataUsingEncoding:NSUTF8StringEncoding];
 NSRange a=[data rangeOfData:start options:0 range:NSMakeRange(0,data.length)];if(a.location==NSNotFound)return @{};
 NSRange b=[data rangeOfData:end options:0 range:NSMakeRange(a.location,data.length-a.location)];if(b.location==NSNotFound)return @{};
 id value=[NSPropertyListSerialization propertyListWithData:[data subdataWithRange:NSMakeRange(a.location,NSMaxRange(b)-a.location)] options:NSPropertyListImmutable format:nil error:nil];
 return [value isKindOfClass:NSDictionary.class]?value:@{};
}
NSDictionary *ZSTerminalDirectoryPickerDiagnostics(void){
 NSBundle *bundle=NSBundle.mainBundle;NSDictionary *e=TFShareSignedEntitlements(BoundedFile(bundle.executablePath,64ULL*1024*1024));
 NSData *profile=BoundedFile([bundle.bundlePath stringByAppendingPathComponent:@"embedded.mobileprovision"],4ULL*1024*1024);
 NSMutableDictionary *r=[ZSTerminalDirectorySigningChecks(bundle.bundleIdentifier,e,ProfileMetadata(profile)) mutableCopy];
 r[@"bundleID"]=bundle.bundleIdentifier?:@"";r[@"embeddedProfilePresent"]=@(profile!=nil);
 r[@"supportsOpeningDocumentsInPlace"]=@([bundle.infoDictionary[@"LSSupportsOpeningDocumentsInPlace"] boolValue]);
 r[@"fileSharingEnabled"]=@([bundle.infoDictionary[@"UIFileSharingEnabled"] boolValue]);
 return r;
}
