#import "RuntimeDiagnostics.h"
#import <CommonCrypto/CommonDigest.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
static NSString *Hash(NSData *d){if(!d)return @"unavailable";unsigned char h[CC_SHA256_DIGEST_LENGTH];CC_SHA256(d.bytes,(CC_LONG)d.length,h);NSMutableString *s=[NSMutableString new];for(int i=0;i<sizeof(h);i++)[s appendFormat:@"%02x",h[i]];return s;}
static BOOL Span(NSUInteger n,uint64_t off,uint64_t len){return off<=n&&len<=n-off;}
NSString *TFResolvedOptimization(NSDictionary *c){NSString *v=c[@"optimization"]?:[NSUserDefaults.standardUserDefaults stringForKey:@"StudioOptimization"]?:@"release-speed";if([v isEqual:@"debug"])return @"-O0";if([v isEqual:@"release-size"])return @"-Os";if([v isEqual:@"release-speed"])return @"-O2";return [@[@"-O0",@"-O1",@"-O2",@"-O3",@"-Os",@"-Oz"] containsObject:v]?v:@"-O2";}
BOOL TFShouldStripSymbols(NSDictionary *config){
 NSString *policy=config[@"symbolPolicy"]?:[NSUserDefaults.standardUserDefaults stringForKey:@"StudioSymbolPolicy"]?:@"auto";
 return [policy isEqual:@"auto"]&&![TFResolvedOptimization(config) isEqual:@"-O0"];
}
// Verify section identity before using full local symbols for a stripped image.
static NSDictionary *RuntimeSections(NSData *data){
 if(data.length<sizeof(struct mach_header_64))return nil;
 const uint8_t *b=data.bytes;struct mach_header_64 h;memcpy(&h,b,sizeof(h));
 if(h.magic!=MH_MAGIC_64||h.filetype!=MH_DYLIB||!Span(data.length,sizeof(h),h.sizeofcmds))return nil;
 uint64_t off=sizeof(h),limit=sizeof(h)+h.sizeofcmds;NSMutableDictionary *out=[NSMutableDictionary new];
 out[@"cpu"]=@[@(h.cputype),@(h.cpusubtype),@(h.flags)];
 for(uint32_t i=0;i<h.ncmds;i++){
  struct load_command lc;if(!Span(limit,off,sizeof(lc)))return nil;memcpy(&lc,b+off,sizeof(lc));
  if(lc.cmdsize<sizeof(lc)||!Span(limit,off,lc.cmdsize))return nil;
  if(lc.cmd==LC_SEGMENT_64){
   struct segment_command_64 seg;if(lc.cmdsize<sizeof(seg))return nil;memcpy(&seg,b+off,sizeof(seg));
   if(seg.nsects>(lc.cmdsize-sizeof(seg))/sizeof(struct section_64))return nil;
   if(strncmp(seg.segname,"__LINKEDIT",16)!=0){
    NSString *segment=[[NSString alloc]initWithBytes:seg.segname length:strnlen(seg.segname,16) encoding:NSUTF8StringEncoding];if(!segment)return nil;
    out[[@"segment/" stringByAppendingString:segment]]=@[@(seg.vmaddr),@(seg.vmsize),@(seg.initprot),@(seg.maxprot)];
    for(uint32_t j=0;j<seg.nsects;j++){
     struct section_64 sec;memcpy(&sec,b+off+sizeof(seg)+j*sizeof(sec),sizeof(sec));
     NSString *name=[[NSString alloc]initWithBytes:sec.sectname length:strnlen(sec.sectname,16) encoding:NSUTF8StringEncoding];if(!name)return nil;
     BOOL zero=(sec.flags&SECTION_TYPE)==S_ZEROFILL||(sec.flags&SECTION_TYPE)==S_THREAD_LOCAL_ZEROFILL||(sec.flags&SECTION_TYPE)==S_GB_ZEROFILL;
     if(!zero&&!Span(data.length,sec.offset,sec.size))return nil;
     NSString *key=[NSString stringWithFormat:@"%@/%@",segment,name];if(out[key])return nil;
     NSData *bytes=zero?NSData.data:[data subdataWithRange:NSMakeRange(sec.offset,(NSUInteger)sec.size)];
     out[key]=@[@(sec.addr),@(sec.size),@(sec.flags),bytes];
    }
   }
  }
  off+=lc.cmdsize;
 }
 return out.count>1?out:nil;
}
NSDictionary *TFReleaseSymbolIndex(NSData *debug,NSData *release,NSError **error){
 NSDictionary *a=RuntimeSections(debug),*b=RuntimeSections(release);NSDictionary *full=TFBinaryIndex(debug),*small=TFBinaryIndex(release);
 if(!a||![a isEqual:b]||![full[@"uuid"] length]||![small[@"uuid"] length]){if(error)*error=[NSError errorWithDomain:@"Dylix.Symbols" code:1 userInfo:@{NSLocalizedDescriptionKey:@"الإفراج بعد الشفرة، لا تتطابق البيانات الجارية أو النطاق الشاذ مع النسخة الكاملة، وتوقف التصدير، وحزم."}];return nil;}
 NSMutableDictionary *index=[small mutableCopy];index[@"symbols"]=full[@"symbols"]?:@[];index[@"debugUUID"]=full[@"uuid"];index[@"debugSHA256"]=full[@"sha256"];index[@"runtimeSectionsVerified"]=@YES;return index;
}
NSDictionary *TFBinaryIndex(NSData *d){
 if(d.length<sizeof(struct mach_header_64))return @{};const uint8_t *b=d.bytes;struct mach_header_64 h;memcpy(&h,b,sizeof(h));if(h.magic!=MH_MAGIC_64||!Span(d.length,sizeof(h),h.sizeofcmds)||h.ncmds>10000)return @{};
 uint64_t off=sizeof(h),base=UINT64_MAX;NSString *uuid=@"";struct symtab_command st={0};NSMutableIndexSet *codeSections=[NSMutableIndexSet new];NSUInteger sectionID=0;NSMutableDictionary *sectionEnds=[NSMutableDictionary new];
 for(uint32_t i=0;i<h.ncmds;i++){struct load_command c;if(!Span(sizeof(h)+h.sizeofcmds,off,sizeof(c)))return @{};memcpy(&c,b+off,sizeof(c));if(c.cmdsize<sizeof(c)||!Span(sizeof(h)+h.sizeofcmds,off,c.cmdsize))return @{};
 if(c.cmd==LC_UUID&&c.cmdsize>=sizeof(struct uuid_command)){struct uuid_command u;memcpy(&u,b+off,sizeof(u));uuid=[[NSUUID alloc] initWithUUIDBytes:u.uuid].UUIDString;}
 if(c.cmd==LC_SYMTAB&&c.cmdsize>=sizeof(st))memcpy(&st,b+off,sizeof(st));
 if(c.cmd==LC_SEGMENT_64&&c.cmdsize>=sizeof(struct segment_command_64)){struct segment_command_64 s;memcpy(&s,b+off,sizeof(s));if(s.filesize&&s.fileoff==0)base=MIN(base,s.vmaddr);if(s.nsects>(c.cmdsize-sizeof(s))/sizeof(struct section_64))return @{};for(uint32_t j=0;j<s.nsects;j++){struct section_64 sec;memcpy(&sec,b+off+sizeof(s)+j*sizeof(sec),sizeof(sec));sectionID++;if(sec.flags&(S_ATTR_PURE_INSTRUCTIONS|S_ATTR_SOME_INSTRUCTIONS)){[codeSections addIndex:sectionID];if(sec.size<=UINT64_MAX-sec.addr)sectionEnds[@(sectionID)]=@(sec.addr+sec.size);}}}
 off+=c.cmdsize;}
 if(base==UINT64_MAX)base=0;NSMutableArray *symbols=[NSMutableArray new];if(st.nsyms<=1000000&&Span(d.length,st.symoff,(uint64_t)st.nsyms*sizeof(struct nlist_64))&&Span(d.length,st.stroff,st.strsize))for(uint32_t i=0;i<st.nsyms;i++){struct nlist_64 n;memcpy(&n,b+st.symoff+i*sizeof(n),sizeof(n));if((n.n_type&N_STAB)||(n.n_type&N_TYPE)!=N_SECT||![codeSections containsIndex:n.n_sect]||n.n_value<base||n.n_un.n_strx>=st.strsize)continue;const char *p=(const char *)b+st.stroff+n.n_un.n_strx;size_t max=st.strsize-n.n_un.n_strx;const char *end=memchr(p,0,max);if(!end)continue;NSString *name=[[NSString alloc] initWithBytes:p length:end-p encoding:NSUTF8StringEncoding];if(name.length)[symbols addObject:@{@"name":name,@"offset":@(n.n_value-base),@"end":@([sectionEnds[@(n.n_sect)] unsignedLongLongValue]>=base?[sectionEnds[@(n.n_sect)] unsignedLongLongValue]-base:n.n_value-base)}];}
 [symbols sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [a[@"offset"] compare:b[@"offset"]];}];return @{@"uuid":uuid,@"sha256":Hash(d),@"bytes":@(d.length),@"symbols":symbols,@"symbolication":@"أقرب رمز للنص؛ لا توجد إشارة مرجعية"};
}
NSDictionary *TFBuildProvenance(NSString *root,NSArray *sources,NSDictionary *config,NSString *build){NSMutableArray *inputs=[NSMutableArray new];NSDirectoryEnumerator *en=[NSFileManager.defaultManager enumeratorAtPath:root];NSUInteger count=0;for(NSString *f in en){if([f hasPrefix:@"."]||[f containsString:@"/."]){[en skipDescendants];continue;}if(![@[@"m",@"mm",@"h",@"hpp",@"c",@"cc",@"cpp",@"x",@"xm",@"plist",@"json"] containsObject:f.pathExtension]&&![@[@"Makefile",@"control"] containsObject:f.lastPathComponent])continue;NSString *p=[root stringByAppendingPathComponent:f];if(![[p stringByResolvingSymlinksInPath] hasPrefix:[[root stringByResolvingSymlinksInPath] stringByAppendingString:@"/"]])continue;NSDictionary *a=[NSFileManager.defaultManager attributesOfItemAtPath:p error:nil];if(a.fileSize>16*1024*1024)continue;[inputs addObject:@{@"file":f,@"sha256":Hash([NSData dataWithContentsOfFile:p]),@"bytes":@(a.fileSize)}];if(++count>=5000)break;}
 return @{@"schema":@1,@"buildID":build.lastPathComponent,@"compiler":@"Clang / LLVM 14",@"sdk":[NSString stringWithFormat:@"iPhoneOS %@ (embedded)",@"16.4 enhanced"],@"optimization":TFResolvedOptimization(config),@"profile":config[@"optimization"]?:[NSUserDefaults.standardUserDefaults stringForKey:@"StudioOptimization"]?:@"release-speed",@"symbolPolicy":config[@"symbolPolicy"]?:[NSUserDefaults.standardUserDefaults stringForKey:@"StudioSymbolPolicy"]?:@"auto",@"stripSymbols":@(TFShouldStripSymbols(config)),@"effectiveConfiguration":config,@"compiledSources":sources,@"inputs":inputs,@"runtimeVerification":@"غير مصدق عليها: تم تجميعها بالنيابة فقط، الربط والحزمة كاملة."};}
NSArray *TFRuntimeRisks(NSString *root){NSMutableArray *out=[NSMutableArray new];NSDirectoryEnumerator *en=[NSFileManager.defaultManager enumeratorAtPath:root];NSUInteger examined=0;for(NSString *f in en){if([f hasPrefix:@"."]||[f containsString:@"/."]){[en skipDescendants];continue;}if(![@[@"m",@"mm",@"xm",@"x",@"h"] containsObject:f.pathExtension])continue;NSString *p=[root stringByAppendingPathComponent:f];if(![[p stringByResolvingSymlinksInPath] hasPrefix:[[root stringByResolvingSymlinksInPath] stringByAppendingString:@"/"]])continue;NSDictionary *a=[NSFileManager.defaultManager attributesOfItemAtPath:p error:nil];if(a.fileSize>2*1024*1024)continue;NSString *s=[NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil];if(!s)continue;
 // Mask comments while preserving byte-independent NSString positions and newlines.
 NSMutableString *clean=[s mutableCopy];NSUInteger state=0;BOOL escape=NO;
 for(NSUInteger k=0;k<s.length;k++){unichar c=[s characterAtIndex:k],next=k+1<s.length?[s characterAtIndex:k+1]:0;BOOL mask=NO;
 if(state==1){mask=YES;if(c=='\n')state=0;}
 else if(state==2){mask=YES;if(c=='*'&&next=='/'){if(k+1<s.length)[clean replaceCharactersInRange:NSMakeRange(k+1,1) withString:@" "];state=0;k++;}}
 else if(state==3||state==4){mask=YES;if(escape)escape=NO;else if(c=='\\')escape=YES;else if((state==3&&c=='"')||(state==4&&c=='\''))state=0;}
 else if(c=='/'&&(next=='/'||next=='*')){state=next=='/'?1:2;mask=YES;}
 else if(c=='"'||c=='\''){state=c=='"'?3:4;mask=YES;}
 if(mask&&c!='\n'&&k<clean.length)[clean replaceCharactersInRange:NSMakeRange(k,1) withString:@" "];
 }

 NSArray *patterns=@[@"setValue\\s*:[^;]{0,2000}\\^[\\s\\S]{0,2000}?forKey\\s*:",@"\\(\\s*\\([^;\\n]{0,300}\\)\\s*objc_msgSend\\s*\\)",@"NSClassFromString\\s*\\("];
 NSArray *messages=@[@"توصيات بشأن المخاطر التشغيلية: مرر KVC الإعدادات block，المُجمع لا يُحقّق من توقيع عودة المضيف. يرجى التحقق من المعايير الفعلية.، رجوعالقيمة والملكية؛ لا تتفادى ذلك فقط بجعله أفضل。",@"توصيات بشأن المخاطر التشغيلية: تحويل القوة objc_msgSend，تحققرجوعالقيمة، البارامترات، الهيكل ABI مع الإعلان المضيف。",@"توصيات بشأن المخاطر التشغيلية: فئة البحث الديناميكيالإصدار المستهدفالفئة، التوقيع والوجود المنهجيان。"];
 for(NSUInteger r=0;r<patterns.count;r++){NSRegularExpression *re=[NSRegularExpression regularExpressionWithPattern:patterns[r] options:0 error:nil];for(NSTextCheckingResult *m in [re matchesInString:clean options:0 range:NSMakeRange(0,clean.length)]){NSUInteger line=1;for(NSUInteger k=0;k<m.range.location;k++)if([clean characterAtIndex:k]=='\n')line++;[out addObject:@{@"file":f,@"path":p,@"line":@(line),@"column":@1,@"severity":@"توصيات بشأن المخاطر التشغيلية（التحقق اليدوي）",@"message":messages[r],@"automaticFix":@NO}];if(out.count>=200)return out;}}if(++examined>=1000)break;}return out;}
static NSDictionary *Dict(id v){return [v isKindOfClass:NSDictionary.class]?v:@{};}
static NSArray *Array(id v){return [v isKindOfClass:NSArray.class]?v:@[];}
static NSString *String(id v){return [v isKindOfClass:NSString.class]?v:@"";}
NSString *TFCrashAnalysis(NSData *data,NSString *documents){if(!data.length||data.length>20*1024*1024)return @"التقرير فارغ أو أكثر 20 MB。";id parsed=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];if(![parsed isKindOfClass:NSDictionary.class]){const char *b=data.bytes;const char *nl=memchr(b,'\n',data.length);if(nl)parsed=[NSJSONSerialization JSONObjectWithData:[data subdataWithRange:NSMakeRange(nl-b+1,data.length-(nl-b+1))] options:0 error:nil];}NSDictionary *r=Dict(parsed);NSArray *images=Array(r[@"usedImages"]),*threads=Array(r[@"threads"]);if(!images.count||!threads.count)return @"غير معترف به على أنه شريط usedImages / threads نعم Apple JSON Collapse Report。";
 NSMutableDictionary *indexes=[NSMutableDictionary new];NSArray *dirs=[NSFileManager.defaultManager contentsOfDirectoryAtPath:documents error:nil];for(NSString *dir in dirs){if(![dir hasPrefix:@"Build-"])continue;NSString *p=[[documents stringByAppendingPathComponent:dir] stringByAppendingPathComponent:@"symbols.json"];NSData *d=[NSData dataWithContentsOfFile:p];if(d.length>30*1024*1024)continue;NSDictionary *side=Dict(d?[NSJSONSerialization JSONObjectWithData:d options:0 error:nil]:nil);for(id entry in Array(side[@"images"])){NSDictionary *idx=Dict(entry);NSString *u=String(idx[@"uuid"]);if(u.length)indexes[u.uppercaseString]=idx;}}
 NSMutableString *text=[NSMutableString stringWithFormat:@"نحن خارج الخط\nالعملية：%@\nغير عادي：%@\nإنهاء الخدمة：%@\n\nExact UUID ماتش لسيمبولز؛ قبالة إلى آخر رمز استقراء، لا استقراءالشفرة المصدريةحسناً。\n",String(r[@"procName"]),Dict(r[@"exception"]),Dict(r[@"termination"])];
 NSUInteger ti=[r[@"faultingThread"] respondsToSelector:@selector(unsignedIntegerValue)]?[r[@"faultingThread"] unsignedIntegerValue]:NSNotFound;for(NSUInteger i=0;i<threads.count;i++)if([Dict(threads[i])[@"triggered"] isKindOfClass:NSNumber.class]&&[Dict(threads[i])[@"triggered"] boolValue]){ti=i;break;}if(ti>=threads.count)return [text stringByAppendingString:@"\nلا يوجد خط خطأ。"];
 [text appendFormat:@"\nالخيوط：%lu\n",(unsigned long)ti];NSUInteger fi=0;for(id frame in Array(Dict(threads[ti])[@"frames"])){NSDictionary *f=Dict(frame);if(++fi>200)break;if(![f[@"imageIndex"] respondsToSelector:@selector(unsignedIntegerValue)]||![f[@"imageOffset"] respondsToSelector:@selector(unsignedLongLongValue)])continue;NSUInteger ii=[f[@"imageIndex"] unsignedIntegerValue];if(ii>=images.count)continue;NSDictionary *im=Dict(images[ii]);NSString *u=String(im[@"uuid"]);uint64_t pc=[f[@"imageOffset"] unsignedLongLongValue];NSDictionary *index=indexes[u.uppercaseString];NSDictionary *best=nil;for(id symbol in Array(index[@"symbols"])){NSDictionary *s=Dict(symbol);if(![s[@"offset"] isKindOfClass:NSNumber.class]||![s[@"end"] isKindOfClass:NSNumber.class]||![s[@"name"] isKindOfClass:NSString.class])continue;if([s[@"offset"] unsignedLongLongValue]<=pc&&pc<[s[@"end"] unsignedLongLongValue]&&(!best||[s[@"offset"] unsignedLongLongValue]>=[best[@"offset"] unsignedLongLongValue]))best=s;}
 [text appendFormat:@"\n#%lu %@ + 0x%llx\nUUID %@\n%@\n",(unsigned long)fi-1,String(im[@"name"]),(unsigned long long)pc,u,index?@"متطابقة مع هذه المؤسسة":@"لا تضاهي هذه المؤسسة من فضلك أبقي هذه المرة symbols.json مع report.json"];
 if(best)[text appendFormat:@"الرمز الحديث：%@ + %llu（لاالشفرة المصدريةخط تحديد المواقع）\n",String(best[@"name"]),(unsigned long long)(pc-[best[@"offset"] unsignedLongLongValue])];else if(String(f[@"symbol"]).length)[text appendFormat:@"رموز مقدمة في التقرير：%@\n",String(f[@"symbol"])];}
 [text appendString:@"\nهذا التقرير يصف حادث سير؛ من النوع الملموس و لوحة المكالمات هي أدلة لأسباب محددة يلزم الجمع بينها وبين الواجهات البينية المضيفةالشفرة المصدريةتحقق. Use previously exported symbol files after historical build clean。"];
 return text;}
