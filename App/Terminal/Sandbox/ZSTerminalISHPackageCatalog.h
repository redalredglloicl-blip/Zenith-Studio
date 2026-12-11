#pragma once
#import <Foundation/Foundation.h>
// Fixed Alpine package IDs. No arbitrary command or user-supplied package name.
static inline NSArray *DXLinuxPackages(void){
 static NSArray *rows;static dispatch_once_t once;dispatch_once(&once,^{NSMutableArray *a=[NSMutableArray new];
 NSArray *specs=@[
 @[@"python3",@"Python 3",@"البرمجة النصية والأتمتة",@"/usr/bin/python3"],
 @[@"py3-pip",@"pip",@"إدارة حزم بايثون",@"/usr/bin/pip3"],
 @[@"nodejs",@"Node.js",@"وقت تشغيل جافا سكريبت",@"/usr/bin/node"],
 @[@"npm",@"npm",@"إدارة حزمة Node.js",@"/usr/bin/npm"],
 @[@"git",@"Git",@"إدارة الإصدار",@"/usr/bin/git"],
 @[@"curl",@"curl",@"طلبات وتنزيلات HTTP",@"/usr/bin/curl"],
 @[@"wget",@"wget",@"أداة التنزيل (إصدار GNU الكامل)",@"/usr/bin/wget"],
 @[@"bash",@"Bash",@"البرنامج النصي شل",@"/bin/bash"],
 @[@"make",@"Make",@"بناء المهام",@"/usr/bin/make"],
 @[@"patch",@"Patch",@"تصحيح كود المصدر",@"/usr/bin/patch"],
 @[@"file",@"File",@"تحديد أنواع الملفات الثنائية",@"/usr/bin/file"],
 @[@"binutils",@"Binutils",@"readelf · objdump · nm",@"/usr/bin/readelf"],
 @[@"llvm19",@"LLVM 19",@"التفكيك وتحليل ملف الكائن",@"/usr/bin/llvm-objdump"],
 @[@"dpkg",@"dpkg",@"إدارة حزم DEB واستخراجها",@"/usr/bin/dpkg"],
 @[@"libplist-util",@"أداة بليست",@"تحويل تنسيق plistutil",@"/usr/bin/plistutil"],
 @[@"zip",@"ZIP",@"إنشاء أرشيف ZIP",@"/usr/bin/zip"],
 @[@"unzip",@"Unzip",@"فك ضغط ZIP (الأداة الكاملة)",@"/usr/bin/unzip"],
 @[@"xz",@"XZ",@"ضغط XZ/LZMA",@"/usr/bin/xz"],
 @[@"tar",@"GNU Tar",@"الأرشفة والاسترجاع",@"/bin/tar"],
 @[@"jq",@"jq",@"استعلام JSON ومعالجته",@"/usr/bin/jq"],
 @[@"ripgrep",@"Ripgrep",@"استرجاع النص السريع rg",@"/usr/bin/rg"],
 @[@"openssl",@"OpenSSL",@"الشهادة والملخص وتحليل الترميز",@"/usr/bin/openssl"]];
 for(NSArray *s in specs)[a addObject:@{@"id":[@"apk:" stringByAppendingString:s[0]],@"package":s[0],@"title":s[1],@"detail":s[2],@"path":s[3]}];rows=a.copy;});return rows;
}
static inline NSDictionary *DXLinuxPackage(NSString *identifier){for(NSDictionary *row in DXLinuxPackages())if([row[@"id"] isEqual:identifier])return row;return nil;}
static inline NSString *DXLinuxPackageCommand(NSString *identifier,BOOL removing){NSDictionary *row=DXLinuxPackage(identifier);if(!row)return nil;NSString *p=row[@"package"],*owner=[@".dylix-item-" stringByAppendingString:p];
 if(removing)return [NSString stringWithFormat:@"set -e; if apk info -e '%@' >/dev/null 2>&1; then apk del '%@'; else printf 'Not managed by this installer; no user packages removed.\\n'; exit 3; fi",owner,owner];
 return [NSString stringWithFormat:@"set -e; apk --no-progress add --virtual '%@' '%@'; apk info -e '%@' >/dev/null",owner,p,p];
}
