#import "ZSTerminalISHPackageCatalog.h"
#import "ZSTerminalISHRootCatalog.h"
#import "../ZSTerminalDirectoryRegistry.h"
#import "../ZSTerminalDirectoryAccess.h"
#import "../DXResourceStore.h"
// Dylix embedded host adapter, GPL-3.0-or-later.
// Uses the public/internal C interfaces of OpenMinis/ish-arm64 (GPL-3.0).
// Boot/PTY integration structure researched in OpenMinis and Kelivo;
// see Vendor/iSH/DYLIX-NOTICE.md for pinned source, patches and licenses.
#import "ZSTerminalISHRuntime.h"
#import "ZSTerminalISHEnvironment.h"
#import "../ZSTerminalHelpers.h"
#import <TargetConditionals.h>
#import <math.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <errno.h>
#include <sys/socket.h>
#include <resolv.h>
#include <arpa/inet.h>
#include <netdb.h>
#if DYLIX_HAS_ISH
#define ISH_INTERNAL
#define GUEST_ARM64 1
#define ENGINE_ASBESTOS 1
#include "kernel/init.h"
#include "kernel/calls.h"
#include "kernel/mm.h"
#include "kernel/fs.h"
#include "fs/fake.h"
#include "fs/tty.h"
#include "fs/devices.h"
#include "fs/fd.h"
#include "fs/path.h"
#include "fs/real.h"
#include "kernel/errno.h"
#include "tools/fakefs.h"
#include <os/proc.h>
#include <mach/mach.h>
#endif

NSNotificationName const ZSTerminalISHTerminalOutput=@"Dylix.ISH.TerminalOutput";
NSNotificationName const ZSTerminalISHStatusChanged=@"Dylix.ISH.StatusChanged";
static NSString *const RootfsSHA=@"f31202c4070c4ef7de9e157e1bd01cb4da3a2150035d74ea5372c5e86f1efac1";
static NSError *ISHError(NSString *text){return [NSError errorWithDomain:@"Dylix.ISH" code:1 userInfo:@{NSLocalizedDescriptionKey:text}];}
static NSUInteger ProcessRingLimit(void){NSUInteger value=[NSUserDefaults.standardUserDefaults integerForKey:@"DylixISHProcessOutputLimit"];if(!value)value=1024*1024;return MIN(8*1024*1024,MAX(256*1024,value));}
static NSUInteger ProcessConcurrencyLimit(void){NSUInteger value=[NSUserDefaults.standardUserDefaults integerForKey:@"DylixISHProcessConcurrencyLimit"];if(!value)value=8;return MIN(8,MAX(4,value));}
static NSString *ArchivePath(void){return [NSBundle.mainBundle pathForResource:@"alpine-minirootfs-3.21.0-aarch64" ofType:@"tar.gz" inDirectory:@"iSH"];}
static NSString *EnvironmentKey(void){return ZSTerminalISHEnvironment.sharedKey;}
static NSString *ToolKey(NSString *session){return EnvironmentKey();}
static NSString *SessionKey(NSString *sid){return ZSTerminalDigest([sid dataUsingEncoding:NSUTF8StringEncoding]);}
static void Main(void (^block)(void)){dispatch_async(dispatch_get_main_queue(),block);}

#if DYLIX_HAS_ISH
static BOOL GuestPath(NSString *path,BOOL missing,NSError **error){
 if(![path isKindOfClass:NSString.class]||!path.isAbsolutePath||path.length>4096||[path.pathComponents containsObject:@".."]||[path rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound){if(error)*error=ISHError(@"مسار Linux غير صالح");return NO;}
 NSString *prefix=@"";for(NSString *part in path.pathComponents){if([part isEqual:@"/"]||[part isEqual:@"."])continue;prefix=[prefix stringByAppendingFormat:@"/%@",part];struct statbuf st={0};int e=generic_statat(AT_PWD,prefix.UTF8String,&st,false);if(e<0){if(missing&&[prefix isEqual:path.stringByStandardizingPath]&&e==_ENOENT)return YES;if(error)*error=ISHError(@"المسار غير قابل للقراءة أو الدليل الأصلي غير موجود");return NO;}if(S_ISLNK(st.mode)||(!S_ISREG(st.mode)&&!S_ISDIR(st.mode))){if(error)*error=ISHError(@"لا يتبع الروابط، ولا يصل إلى الأجهزة أو الملفات الخاصة");return NO;}}
 return YES;
}
static BOOL GuestTree(NSString *root,NSMutableArray *rows,NSUInteger depth,uint64_t *bytes,NSError **error){
 if(depth>24||rows.count>=1000){if(error)*error=ISHError(@"يحتوي الدليل على أكثر من 24 مستوى أو 1000 عنصر، يرجى تضييق النطاق");return NO;}
 struct statbuf st={0};if(!GuestPath(root,NO,error)||generic_statat(AT_PWD,root.UTF8String,&st,false)<0)return NO;
 if(S_ISREG(st.mode)){if(st.size<0||(uint64_t)st.size>64*1024*1024||*bytes>64*1024*1024-(uint64_t)st.size){if(error)*error=ISHError(@"حد معالجة الدليل هو 64 ميجابايت");return NO;}*bytes+=st.size;}
 [rows addObject:@{@"path":root,@"kind":S_ISDIR(st.mode)?@"directory":@"file",@"bytes":@(st.size)}];
 if(S_ISDIR(st.mode)){struct fd *dir=generic_open(root.UTF8String,O_RDONLY_|O_DIRECTORY_|O_NOFOLLOW_,0);if(IS_ERR(dir)){if(error)*error=ISHError(@"لا يمكن فتح الدليل");return NO;}struct dir_entry item;int e=0;BOOL ok=YES;while((e=dir->ops->readdir(dir,&item))>0){NSString *name=[NSString stringWithUTF8String:item.name];if(!name||[name isEqual:@"."]||[name isEqual:@".."])continue;if(!GuestTree([root stringByAppendingPathComponent:name],rows,depth+1,bytes,error)){ok=NO;break;}}fd_close(dir);if(e<0){if(error)*error=ISHError(@"قراءة الدليل غير مكتملة");ok=NO;}return ok;}
 return YES;
}
static NSData *GuestRead(NSString *path,NSUInteger limit,NSError **error){
 if(!GuestPath(path,NO,error))return nil;struct fd *fd=generic_open(path.UTF8String,O_RDONLY_|O_NOFOLLOW_|O_NONBLOCK_,0);if(IS_ERR(fd)){if(error)*error=ISHError(@"لا يمكن فتح الملف");return nil;}NSMutableData *data=[NSMutableData new];ssize_t n=0;uint8_t buf[16384];if(!S_ISREG(fd->type)){if(error)*error=ISHError(@"قراءة الملفات العادية فقط");fd_close(fd);return nil;}while((n=fd->ops->read(fd,buf,sizeof(buf)))>0){if(data.length+(NSUInteger)n>limit){if(error)*error=ISHError(@"محتوى القراءة يتجاوز الحد");fd_close(fd);return nil;}[data appendBytes:buf length:n];}fd_close(fd);if(n<0){if(error)*error=ISHError(@"فشلت قراءة الملف");return nil;}return data;
}
static NSDictionary *GuestAdvanced(NSString *operation,NSString *path,NSDictionary *args,NSError **error){
 if([@[@"search",@"tree"] containsObject:operation]){
  NSMutableArray *tree=[NSMutableArray new];uint64_t bytes=0;if(!GuestTree(path,tree,0,&bytes,error))return nil;NSMutableArray *items=[NSMutableArray new],*skipped=[NSMutableArray new];NSUInteger textBytes=0;NSString *query=args[@"query"];
  if([operation isEqual:@"search"]&&(![query isKindOfClass:NSString.class]||!query.length||query.length>200)){*error=ISHError(@"الرجاء إدخال عبارة بحث مكونة من 1 إلى 200 حرف");return nil;}
  for(NSDictionary *row in tree){if([operation isEqual:@"search"]){if([row[@"path"] rangeOfString:query options:NSCaseInsensitiveSearch].location!=NSNotFound){if(items.count<200)[items addObject:row];else [skipped addObject:row[@"path"]];}continue;}
   if(![row[@"kind"] isEqual:@"file"])continue;NSData *data=[row[@"bytes"] unsignedLongLongValue]<=256*1024?GuestRead(row[@"path"],256*1024,nil):nil;NSString *content=data?[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding]:nil;
   if(!content||items.count>=24||textBytes+data.length>1024*1024){[skipped addObject:row[@"path"]];continue;}textBytes+=data.length;[items addObject:@{@"path":row[@"path"],@"relative":[row[@"path"] isEqual:path]?[path lastPathComponent]:[row[@"path"] substringFromIndex:path.length+([path hasSuffix:@"/"]?0:1)],@"content":content,@"sha256":ZSTerminalDigest(data),@"bytes":@(data.length)}];
  }return @{@"items":items,@"skipped":skipped,@"truncated":@(skipped.count>0),@"path":path,@"project_modified":@NO};
 }
 NSArray *sources=args[@"paths"];NSString *destination=args[@"destination"];BOOL move=[operation isEqual:@"move"]||[operation isEqual:@"rename"];
 if([operation isEqual:@"rename"])sources=@[path];
 if(![sources isKindOfClass:NSArray.class]||!sources.count||sources.count>50||!GuestPath(destination,[operation isEqual:@"rename"],error)){if(!*error)*error=ISHError(@"الرجاء تحديد 1-50 عنصرًا ودليل هدف صالحًا");return nil;}
 if(![destination hasPrefix:@"/workspace/"]&&![destination isEqual:@"/workspace"]){*error=ISHError(@"نسخ ونقل الأهداف فقط/مساحة العمل");return nil;}
 NSMutableArray *plans=[NSMutableArray new];NSMutableSet *targets=[NSMutableSet new];uint64_t bytes=0;
 for(id source in sources){if(![source isKindOfClass:NSString.class]||!GuestPath(source,NO,error))return nil;NSString *src=[source stringByStandardizingPath];if(move&&![src hasPrefix:@"/workspace/"]){*error=ISHError(@"يقتصر النقل وإعادة التسمية على الملفات الموجودة في /workspace");return nil;}
  NSString *dest=[operation isEqual:@"rename"]?destination:[destination stringByAppendingPathComponent:src.lastPathComponent];dest=dest.stringByStandardizingPath;struct statbuf st={0};if([dest isEqual:src]||[dest hasPrefix:[src stringByAppendingString:@"/"]]||[targets containsObject:dest]||generic_statat(AT_PWD,dest.UTF8String,&st,false)!=_ENOENT){*error=ISHError(@"الهدف موجود بالفعل، أو أنه مكرر، أو موجود داخل الدليل المصدر ولم تتم الكتابة فوق أي ملفات.");return nil;}
  for(NSDictionary *plan in plans)if([src hasPrefix:[plan[@"source"] stringByAppendingString:@"/"]]||[plan[@"source"] hasPrefix:[src stringByAppendingString:@"/"]]){*error=ISHError(@"لا يمكن تحديد الدليل ومفاتيحه الفرعية في وقت واحد");return nil;}
  NSMutableArray *tree=[NSMutableArray new];if(!GuestTree(src,tree,0,&bytes,error))return nil;[targets addObject:dest];[plans addObject:@{@"source":src,@"target":dest,@"tree":tree}];
 }
 NSMutableArray *created=[NSMutableArray new],*moved=[NSMutableArray new];
 for(NSDictionary *plan in plans){NSString *src=plan[@"source"],*dest=plan[@"target"];if(move){if(generic_renameat(AT_PWD,src.UTF8String,AT_PWD,dest.UTF8String)<0){*error=ISHError(@"فشلت عملية النقل ويتم إرجاع العناصر المنقولة.");break;}[moved addObject:plan];continue;}
  for(NSDictionary *row in plan[@"tree"]){NSString *p=[dest stringByAppendingString:[row[@"path"] substringFromIndex:src.length]];if([row[@"kind"] isEqual:@"directory"]){if(generic_mkdirat(AT_PWD,p.UTF8String,0700)<0){*error=ISHError(@"فشلت نسخة الدليل");break;}[created addObject:@{@"path":p,@"directory":@YES}];continue;}
   NSData *data=GuestRead(row[@"path"],64*1024*1024,error);if(!data)break;struct fd *out=generic_open(p.UTF8String,O_WRONLY_|O_CREAT_|O_EXCL_|O_NOFOLLOW_,0600);if(IS_ERR(out)){*error=ISHError(@"فشل نسخ الملف دون الكتابة فوق الوجهة الموجودة");break;}[created addObject:@{@"path":p,@"directory":@NO}];NSUInteger at=0;while(at<data.length){ssize_t n=out->ops->write(out,(const uint8_t *)data.bytes+at,data.length-at);if(n<=0){*error=ISHError(@"فشل نسخ الكتابة");break;}at+=n;}fd_close(out);if(*error)break;
  }if(*error)break;
 }
 if(*error){BOOL rollback=YES;for(NSDictionary *row in moved.reverseObjectEnumerator)rollback&=generic_renameat(AT_PWD,[row[@"target"] UTF8String],AT_PWD,[row[@"source"] UTF8String])==0;for(NSDictionary *row in created.reverseObjectEnumerator)rollback&=([row[@"directory"] boolValue]?generic_rmdirat(AT_PWD,[row[@"path"] UTF8String]):generic_unlinkat(AT_PWD,[row[@"path"] UTF8String]))==0;if(!rollback)*error=ISHError(@"فشلت العملية وفشل التراجع الجزئي، يرجى إعادة التحقق من دليلي المصدر والهدف؛ لم تتم الكتابة فوق الملفات الموجودة");return nil;}
 return @{@"operation":operation,@"count":@(plans.count),@"bytes":@(bytes),@"destination":destination,@"project_modified":@NO};
}
#endif

@interface DylixISHJob : NSObject
@property BOOL toolInstall;
#if DYLIX_HAS_ISH
@property struct fs_info *workingFS;
#endif
@property NSString *session,*key,*command,*processID;
@property BOOL managed,raw;
@property int rawIn,rawOut,rawErr;
@property NSString *executable;
@property NSArray *arguments;
@property NSDictionary *environment;
@property NSMutableData *rawBuffer,*rawErrors,*rawPending;
@property uint64_t totalBytes;
@property int exitStatus;
@property NSTimeInterval finishedAt;
@property NSMutableDictionary<NSNumber *,NSNumber *> *listeners;
@property NSMutableData *tail,*pendingOutput;
@property NSString *spoolPath;
@property uint64_t spooledBytes;
@property NSTimeInterval start;
@property int pid,ttyNumber;
@property void *nativeTTY;
@property uint64_t context;
@property BOOL terminal,done,cancelled,timedOut,truncated,flushScheduled;
@property(copy) void (^output)(NSData *);
@property(copy) void (^completion)(NSDictionary *,NSError *);
@end
@implementation DylixISHJob
- (void)dealloc{
#if DYLIX_HAS_ISH
 if(_workingFS)fs_info_release(_workingFS);
#endif
}
- (instancetype)init{if((self=[super init])){_rawIn=_rawOut=_rawErr=-1;_ttyNumber=-1;}return self;}
@end

@interface ZSTerminalISHRuntime ()
@property dispatch_queue_t queue;
@property NSMutableDictionary<NSString *,NSString *> *mounts;
@property NSMutableSet *externalMounts;
@property NSMutableDictionary<NSNumber *,DylixISHJob *> *jobs;
@property NSMutableDictionary<NSString *,DylixISHJob *> *terminals;
@property NSMutableDictionary<NSString *,NSMutableData *> *replays;
@property NSMutableDictionary<NSString *,NSString *> *states;
@property NSMutableDictionary<NSString *,DylixISHJob *> *processJobs;
@property NSMutableSet<NSString *> *autoDeveloperSessions;
@property NSMutableDictionary *toolOperations;
@property NSMutableSet<NSString *> *autoReverseSessions;
@property NSMutableDictionary *projectRoots;
@property BOOL booted,bootFailed;
@property NSString *failure;
- (void)receive:(NSData *)data tty:(int)number;
- (void)exited:(int)pid status:(int)status;
- (void)listener:(uint64_t)context fd:(int)fd port:(unsigned)port active:(BOOL)active;
@end

#if DYLIX_HAS_ISH
#include "ZSTerminalISHDirectoryFS.inc"
static struct task *DylixInit;
struct fs_ops; int do_mount(const struct fs_ops *fs, const char *source, const char *point, const char *info, int flags);
// Raw guest pipes: no shell interpolation, PTY echo, or stderr/protocol mixing.
static ssize_t RawRead(struct fd *fd,void *buf,size_t size){for(;;){ssize_t n=read(fd->real_fd,buf,size);if(n>=0)return n;if(errno!=EINTR)return errno_map();lock(&current->sighand->lock);BOOL pending=!!(current->pending&~current->blocked);unlock(&current->sighand->lock);if(pending)return _EINTR;}}
static ssize_t RawWrite(struct fd *fd,const void *buf,size_t size){for(;;){ssize_t n=write(fd->real_fd,buf,size);if(n>=0)return n;if(errno!=EINTR)return errno_map();lock(&current->sighand->lock);BOOL pending=!!(current->pending&~current->blocked);unlock(&current->sighand->lock);if(pending)return _EINTR;}}
static int RawClose(struct fd *fd){return close(fd->real_fd)==0?0:errno_map();}
static const struct fd_ops RawOps={.read=RawRead,.write=RawWrite,.close=RawClose,.poll=realfs_poll,.getflags=realfs_getflags,.setflags=realfs_setflags};

extern void (*dylix_listener_hook)(uint64_t,int,unsigned,bool);
static void ListenerChanged(uint64_t context,int fd,unsigned port,bool active){[[ZSTerminalISHRuntime shared] listener:context fd:fd port:port active:active];}
static int ConsoleWrite(struct tty *tty,const void *buf,size_t len,bool blocking){return (int)len;}
static int TTYInit(struct tty *tty){return 0;}
static void TTYCleanup(struct tty *tty){}
static int PTYWrite(struct tty *tty,const void *buf,size_t len,bool blocking){
    if(len){@autoreleasepool{[[ZSTerminalISHRuntime shared] receive:[NSData dataWithBytes:buf length:len] tty:tty->num];}}
    return (int)len;
}
static struct tty_driver_ops ConsoleOps={.init=TTYInit,.write=ConsoleWrite,.cleanup=TTYCleanup};
DEFINE_TTY_DRIVER(DylixConsole,&ConsoleOps,TTY_CONSOLE_MAJOR,8);
static struct tty_driver_ops PTYOps={.init=TTYInit,.write=PTYWrite,.cleanup=TTYCleanup};
static struct tty_driver DylixPTY={.ops=&PTYOps};
static void GuestExit(struct task *task,int status){[[ZSTerminalISHRuntime shared] exited:task->pid status:status];}
extern void (*exit_hook)(struct task *,int);
static _Atomic bool MemoryCritical;
static void MemoryStatus(void){
    task_vm_info_data_t info;mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    if(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count)!=KERN_SUCCESS)return;
#if TARGET_OS_SIMULATOR
    uint64_t limit=NSProcessInfo.processInfo.physicalMemory/2;
    uint64_t avail=limit>info.phys_footprint?limit-info.phys_footprint:0;
#else
    uint64_t avail=os_proc_available_memory(),limit=info.phys_footprint+avail;
#endif
    ish_set_memory_status(limit,avail,atomic_load(&MemoryCritical));
}
static void StartMemoryMonitor(void){
    static dispatch_once_t once;dispatch_once(&once,^{
        dispatch_queue_t q=dispatch_queue_create("dylix.ish.memory",DISPATCH_QUEUE_SERIAL);
        static dispatch_source_t timer,pressure;
        timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,q);
        dispatch_source_set_timer(timer,DISPATCH_TIME_NOW,250*NSEC_PER_MSEC,50*NSEC_PER_MSEC);
        dispatch_source_set_event_handler(timer,^{MemoryStatus();});dispatch_resume(timer);
        pressure=dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE,0,DISPATCH_MEMORYPRESSURE_NORMAL|DISPATCH_MEMORYPRESSURE_WARN|DISPATCH_MEMORYPRESSURE_CRITICAL,q);
        dispatch_source_set_event_handler(pressure,^{atomic_store(&MemoryCritical,(dispatch_source_get_data(pressure)&DISPATCH_MEMORYPRESSURE_CRITICAL)!=0);MemoryStatus();});dispatch_resume(pressure);
        ish_set_memory_refresh_hook(MemoryStatus);MemoryStatus();
    });
}
// Follow the device DNS instead of hard-coded public servers (which fail on
// captive/VPN/local networks). Public resolver APIs, independently adapted;
// upstream iSH also mirrors resolv.conf, see its GPL AppDelegate.m.
static NSData *DeviceDNS(void){
 struct __res_state resolver={0};NSMutableArray *ipv4=[NSMutableArray new],*ipv6=[NSMutableArray new];
 if(res_ninit(&resolver)==0){union res_sockaddr_union servers[8];int count=res_getservers(&resolver,servers,8);for(int i=0;i<count&&i<8;i++){struct sockaddr *address=(void *)&servers[i];char host[NI_MAXHOST]={0};if(address->sa_len&&getnameinfo(address,address->sa_len,host,sizeof(host),NULL,0,NI_NUMERICHOST)==0){NSString *line=[NSString stringWithFormat:@"nameserver %s",host];if(address->sa_family==AF_INET)[ipv4 addObject:line];else if(address->sa_family==AF_INET6)[ipv6 addObject:line];}}res_ndestroy(&resolver);}
 NSMutableArray *lines=[NSMutableArray arrayWithObject:@"options timeout:3 attempts:2"];[lines addObjectsFromArray:ipv4];[lines addObjectsFromArray:ipv6];if(lines.count==1)[lines addObject:@"nameserver 1.1.1.1"];
 return [[[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
}
static BOOL InstallRoot(NSString *path,NSError **error){
    NSFileManager *fm=NSFileManager.defaultManager;
    if([fm fileExistsAtPath:[path stringByAppendingPathComponent:@".dylix-rootfs-v1"]])return YES;
    if([fm fileExistsAtPath:path]){if(error)*error=ISHError(@"لم تكتمل تهيئة وضع الحماية وتم الاحتفاظ بالدليل الأصلي؛ يرجى المحاولة مرة أخرى على الصفحة الطرفية أو التحقق من مساحة التخزين.");return NO;}
    NSString *temporary=[path stringByAppendingFormat:@".partial-%@",NSUUID.UUID.UUIDString];
    struct fakefsify_error detail={0};
    BOOL ok=fakefs_import(ArchivePath().fileSystemRepresentation,temporary.fileSystemRepresentation,&detail,(struct progress){0});
    if(!ok){if(error)*error=ISHError([NSString stringWithFormat:@"فشلت تهيئة نظام ملفات Alpine: %s",detail.message?:"unknown"]);free(detail.message);[fm removeItemAtPath:temporary error:nil];return NO;}
    [fm setAttributes:@{NSFilePosixPermissions:@0700} ofItemAtPath:temporary error:nil];
    if(![RootfsSHA writeToFile:[temporary stringByAppendingPathComponent:@".dylix-rootfs-v1"] atomically:YES encoding:NSUTF8StringEncoding error:error]){[fm removeItemAtPath:temporary error:nil];return NO;}
    if(![fm moveItemAtPath:temporary toPath:path error:error]){[fm removeItemAtPath:temporary error:nil];return NO;}
    return YES;
}
static void Devices(void){
    generic_mkdirat(AT_PWD,"/dev",0755);generic_mkdirat(AT_PWD,"/dev/pts",0755);
    generic_mknodat(AT_PWD,"/dev/console",S_IFCHR|0666,dev_make(TTY_CONSOLE_MAJOR,1));
    generic_mknodat(AT_PWD,"/dev/tty",S_IFCHR|0666,dev_make(TTY_ALTERNATE_MAJOR,DEV_TTY_MINOR));
    generic_mknodat(AT_PWD,"/dev/ptmx",S_IFCHR|0666,dev_make(TTY_ALTERNATE_MAJOR,DEV_PTMX_MINOR));
    const char *names[]={"/dev/null","/dev/zero","/dev/full","/dev/random","/dev/urandom"};
    int minors[]={DEV_NULL_MINOR,DEV_ZERO_MINOR,DEV_FULL_MINOR,DEV_RANDOM_MINOR,DEV_URANDOM_MINOR};
    for(int i=0;i<5;i++)generic_mknodat(AT_PWD,names[i],S_IFCHR|0666,dev_make(MEM_MAJOR,minors[i]));
}
static int SetRoot(NSString *mount){
    struct fd *root=generic_open(mount.fileSystemRepresentation,O_RDONLY_,0);
    if(IS_ERR(root))return (int)PTR_ERR(root);
    fd_close(current->fs->root);current->fs->root=root;
    fs_chdir(current->fs,fd_retain(root));
    return 0;
}
static NSData *ArgBuffer(NSArray<NSString *> *args){NSMutableData *d=[NSMutableData new];for(NSString *arg in args){[d appendData:[arg dataUsingEncoding:NSUTF8StringEncoding]];char zero=0;[d appendBytes:&zero length:1];}char zero=0;[d appendBytes:&zero length:1];return d;}
// Only for tasks whose host thread has never started. task_destroy alone does
// not release the filesystem, fd table, address space or process group.
static void DiscardUnstartedTask(struct task *task){
    if(task->files)fdtable_release(task->files);
    if(task->fs)fs_info_release(task->fs);
    if(task->mm)mm_release(task->mm);
    if(task->sighand)sighand_release(task->sighand);
    lock(&pids_lock);task_leave_session(task);list_remove(&task->group->pgroup);
    cond_destroy(&task->group->child_exit);cond_destroy(&task->group->stopped_cond);
    free(task->group);atomic_fetch_sub(&ish_live_guest_procs,1);task_destroy(task);unlock(&pids_lock);
}
#endif

@implementation ZSTerminalISHRuntime
+ (instancetype)shared{static ZSTerminalISHRuntime *r;static dispatch_once_t once;dispatch_once(&once,^{r=[self new];r.queue=dispatch_queue_create("zenith.terminal.runtime",DISPATCH_QUEUE_SERIAL);r.mounts=[NSMutableDictionary new];r.externalMounts=[NSMutableSet new];r.projectRoots=[NSMutableDictionary new];r.jobs=[NSMutableDictionary new];r.terminals=[NSMutableDictionary new];r.replays=[NSMutableDictionary new];r.states=[NSMutableDictionary new];r.processJobs=[NSMutableDictionary new];r.toolOperations=[NSMutableDictionary new];r.autoDeveloperSessions=[NSMutableSet new];r.autoReverseSessions=[NSMutableSet new];});return r;}
+ (BOOL)available{
#if DYLIX_HAS_ISH
    static BOOL valid;static dispatch_once_t once;dispatch_once(&once,^{NSData *archive=[NSData dataWithContentsOfFile:ArchivePath()?:@""];valid=[ZSTerminalDigest(archive) isEqual:RootfsSHA];});return valid;
#else
    return NO;
#endif
}
- (void)setState:(NSString *)state session:(NSString *)session{self.states[SessionKey(session)]=state;Main(^{[NSNotificationCenter.defaultCenter postNotificationName:ZSTerminalISHStatusChanged object:session userInfo:@{@"state":state}];});}
- (void)terminalDetails:(NSString *)session process:(NSString *)processID completion:(void (^)(NSDictionary *))completion{
 dispatch_async(self.queue,^{NSString *key=SessionKey(session),*project=self.projectRoots[key];DylixISHJob *job=processID.length?self.processJobs[processID]:self.terminals[key];if(job&&![job.session isEqual:session])job=nil;
 NSString *defaultPath=project.length?[@"/workspace/projects/" stringByAppendingString:SessionKey(project)]:[@"/workspace/sessions/" stringByAppendingString:key];NSString *cwd=nil;
#if DYLIX_HAS_ISH
 if(job&&!job.done&&job.workingFS){struct fd *pwd=NULL,*root=NULL;struct fs_info *fs=job.workingFS;lock(&fs->lock);if(fs->pwd&&fs->root){pwd=fd_retain(fs->pwd);root=fd_retain(fs->root);}unlock(&fs->lock);
 if(pwd&&root){char path[MAX_PATH+1]={0},base[MAX_PATH+1]={0};if(!generic_getpath(pwd,path)&&!generic_getpath(root,base)){NSString *full=[NSString stringWithUTF8String:path],*prefix=[NSString stringWithUTF8String:base];if([full isEqual:prefix])cwd=@"/";else if([prefix isEqual:@"/"])cwd=full;else if([full hasPrefix:[prefix stringByAppendingString:@"/"]])cwd=[full substringFromIndex:prefix.length];}}if(pwd)fd_close(pwd);if(root)fd_close(root);}
#endif
 NSDictionary *result=@{@"project_name":project.lastPathComponent?:@"",@"default_directory":defaultPath,@"current_directory":cwd?:@"",@"running":@(job&&!job.done),@"process_id":job.processID?:@"",@"manual_terminal":@(job.terminal),@"accessible":@(!processID.length||job!=nil)};Main(^{completion(result);});
 });
}
- (void)configureProject:(NSString *)root session:(NSString *)session{if(!session.length)return;dispatch_async(self.queue,^{self.projectRoots[SessionKey(session)]=root?:@"";});}
- (void)scheduleRootVersion:(NSString *)identifier session:(NSString *)session completion:(void (^)(NSError *))completion{
 dispatch_async(self.queue,^{NSError *error=nil;
#if DYLIX_HAS_ISH
  NSString *key=EnvironmentKey();NSDictionary *entry=nil;for(NSDictionary *row in ZSTerminalISHRootCatalog.catalog)if([row[@"id"] isEqual:identifier])entry=row;
  if(!entry){Main(^{completion(ISHError(@"الإصدار غير موجود في الدليل الثابت الرسمي"));});return;}
  NSString *old=[ZSTerminalISHRootCatalog selection:key][@"id"];if(![ZSTerminalISHRootCatalog select:identifier sessionKey:key error:&error]){Main(^{completion(error);});return;}
  NSString *archive=[ZSTerminalISHRootCatalog archive:key error:&error];[ZSTerminalISHRootCatalog select:old sessionKey:key error:nil];
  NSString *base=ZSTerminalISHEnvironment.basePath,*backup=[base stringByAppendingPathComponent:@"snapshots"],*snapshot=NSUUID.UUID.UUIDString,*folder=[backup stringByAppendingPathComponent:snapshot],*destination=[folder stringByAppendingPathComponent:@"rootfs"];
  NSFileManager *fm=NSFileManager.defaultManager;
  if(!error&&(![backup isEqual:backup.stringByResolvingSymlinksInPath]||![fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&error]))error=error?:ISHError(@"الدليل المرحلي للإصدار غير آمن");
  if(!error){struct fakefsify_error detail={0};if(!fakefs_import(archive.fileSystemRepresentation,destination.fileSystemRepresentation,&detail,(struct progress){0}))error=ISHError([NSString stringWithFormat:@"فشل استيراد الإصدار: %s",detail.message?:"unknown"]);free(detail.message);}
  if(!error&&![entry[@"sha256"] writeToFile:[destination stringByAppendingPathComponent:@".dylix-rootfs-v1"] atomically:YES encoding:NSUTF8StringEncoding error:&error]){}
  if(!error&&![@{@"sessionKey":key,@"createdAt":NSDate.date,@"reason":@"official-version",@"version":identifier} writeToFile:[folder stringByAppendingPathComponent:@"snapshot.plist"] atomically:YES])error=ISHError(@"لا يمكن حفظ بيانات تعريف الإصدار");
  if(!error)[fm setAttributes:@{NSFilePosixPermissions:@0600} ofItemAtPath:[folder stringByAppendingPathComponent:@"snapshot.plist"] error:nil];
  if(!error&&![ZSTerminalISHEnvironment schedule:@"restore" sessionKey:key snapshot:snapshot base:base error:&error]){}
  if(error)[fm removeItemAtPath:folder error:nil];
#else
  error=ISHError(@"لا يحتوي هذا الإصدار على وقت تشغيل iSH");
#endif
  Main(^{completion(error);});
 });
}
- (void)environmentInventory:(void (^)(NSDictionary *))completion{dispatch_async(self.queue,^{NSMutableDictionary *value=[[ZSTerminalISHEnvironment inventoryAtBase:ZSTerminalISHEnvironment.basePath] mutableCopy];value[@"available"]=@([self.class available]);value[@"booted"]=@(self.booted);value[@"archiveSHA256"]=RootfsSHA;value[@"maintenanceRequiresRestart"]=@YES;Main(^{completion(value);});});}
- (void)scheduleMaintenance:(NSString *)operation sessionKey:(NSString *)key snapshot:(NSString *)snapshot completion:(void (^)(NSError *))completion{dispatch_async(self.queue,^{NSError *error=nil;[ZSTerminalISHEnvironment schedule:operation sessionKey:key snapshot:snapshot base:ZSTerminalISHEnvironment.basePath error:&error];Main(^{completion(error);});});}
- (void)deleteEnvironmentSnapshot:(NSString *)identifier completion:(void (^)(NSError *))completion{dispatch_async(self.queue,^{NSError *error=nil;[ZSTerminalISHEnvironment deleteSnapshot:identifier base:ZSTerminalISHEnvironment.basePath error:&error];Main(^{completion(error);});});}
- (void)cancelMaintenance:(void (^)(NSError *))completion{dispatch_async(self.queue,^{NSError *error=nil;[ZSTerminalISHEnvironment cancelPendingAtBase:ZSTerminalISHEnvironment.basePath error:&error];Main(^{completion(error);});});}
- (BOOL)prepare:(NSString *)session error:(NSError **)error{
    if(!session.length||session.length>512||![self.class available]){if(error)*error=ISHError(@"لا يحتوي هذا الإصدار على وقت تشغيل iSH قابل للاستخدام أو فشل التحقق من Alpine.");return NO;}
#if DYLIX_HAS_ISH
    if(self.bootFailed){if(error)*error=ISHError(self.failure?:@"فشل بدء تشغيل Kernel، يرجى إعادة فتح التطبيق.");return NO;}
    NSString *base=[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"Dylix/iSH-v1"];
    if(![NSFileManager.defaultManager createDirectoryAtPath:base withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:error])return NO;
    struct task *saved=current;
    if(!self.booted){
        [self setState:@"تهيئة لينكس" session:session];
        if(![ZSTerminalISHEnvironment applyPendingAtBase:base.stringByResolvingSymlinksInPath error:error])return NO;
        if(![ZSTerminalISHEnvironment prepareSharedAtBase:base.stringByResolvingSymlinksInPath error:error])return NO;
        NSString *bootstrap=[base stringByAppendingPathComponent:@"kernel"];
        if(!InstallRoot(bootstrap,error))return NO;
        int e=mount_root(&fakefs,[[bootstrap stringByAppendingPathComponent:@"data"] fileSystemRepresentation]);
        if(!e)e=become_first_process();
        if(e<0){self.bootFailed=YES;self.failure=[NSString stringWithFormat:@"فشل بدء تشغيل iSH kernel (%d)، يرجى إعادة تشغيل التطبيق والمحاولة مرة أخرى.",e];if(error)*error=ISHError(self.failure);current=saved;return NO;}
        DylixInit=current;DylixInit->thread=pthread_self();
        tty_drivers[TTY_CONSOLE_MAJOR]=&DylixConsole;set_console_device(TTY_CONSOLE_MAJOR,1);
        Devices();create_stdio("/dev/console",TTY_CONSOLE_MAJOR,1);
        generic_mkdirat(AT_PWD,"/sessions",0700);
        exit_hook=GuestExit;dylix_listener_hook=ListenerChanged;StartMemoryMonitor();self.booted=YES;
    }
    current=DylixInit;
    NSString *key=SessionKey(session);
    NSString *environment=EnvironmentKey();
    if(!self.mounts[environment]){
        NSString *root=[base stringByAppendingPathComponent:environment];
        [self setState:@"إعداد بيئة الأدوات المشتركة" session:session];
        if(!InstallRoot(root,error)){current=saved;return NO;}
        NSString *mount=[@"/sessions/" stringByAppendingString:environment];generic_mkdirat(AT_PWD,mount.UTF8String,0700);
        int e=do_mount(&fakefs,[[root stringByAppendingPathComponent:@"data"] fileSystemRepresentation],mount.UTF8String,"",0);
        if(e<0){current=saved;if(error)*error=ISHError([NSString stringWithFormat:@"فشل تحميل بيئة الأداة المشتركة (%d)",e]);return NO;}
        self.mounts[environment]=mount;
        struct fs_info *initFS=DylixInit->fs;DylixInit->fs=fs_info_copy(initFS);e=SetRoot(mount);
        if(!e){Devices();generic_mkdirat(AT_PWD,"/workspace",0755);generic_mkdirat(AT_PWD,"/workspace/imports",0755);generic_mkdirat(AT_PWD,"/workspace/projects",0755);generic_mkdirat(AT_PWD,"/workspace/sessions",0755);generic_mkdirat(AT_PWD,"/tmp",01777);generic_mkdirat(AT_PWD,"/dev/pts",0755);NSString *pts=[mount stringByAppendingString:@"/dev/pts"];do_mount(&devptsfs,"devpts",pts.UTF8String,"",0);}
        fs_info_release(DylixInit->fs);DylixInit->fs=initFS;if(e<0){current=saved;if(error)*error=ISHError(@"فشلت تهيئة البيئة المشتركة");return NO;}
    }
    self.mounts[key]=self.mounts[environment];
    {struct fs_info *initial=DylixInit->fs;DylixInit->fs=fs_info_copy(initial);if(SetRoot(self.mounts[key])==0){generic_mkdirat(AT_PWD,[[ @"/workspace/sessions/" stringByAppendingString:key] UTF8String],0755);NSString *projectRoot=self.projectRoots[key];if(projectRoot.length){generic_mkdirat(AT_PWD,"/workspace/projects",0755);NSString *directory=[@"/workspace/projects/" stringByAppendingString:SessionKey(projectRoot)];generic_mkdirat(AT_PWD,directory.UTF8String,0755);}NSData *dns=DeviceDNS();struct fd *fd=generic_open("/etc/resolv.conf",O_WRONLY_|O_CREAT_|O_TRUNC_,0644);if(!IS_ERR(fd)){fd->ops->write(fd,dns.bytes,dns.length);fd_close(fd);}}fs_info_release(DylixInit->fs);DylixInit->fs=initial;}
    for(NSString *identifier in [[ZSTerminalDirectoryRegistry entries] valueForKey:@"directoryGrant"]){if([[NSUUID alloc]initWithUUIDString:identifier])[self mountDirectory:identifier session:session error:nil];}
    current=saved;[self setState:@"مستعد" session:session];return YES;
#else
    return NO;
#endif
}
#if DYLIX_HAS_ISH
- (BOOL)mountDirectory:(NSString *)identifier session:(NSString *)session error:(NSError **)error{NSString *key=SessionKey(session),*token=[EnvironmentKey() stringByAppendingString:identifier];if([self.externalMounts containsObject:token])return YES;NSString *path=[@"/mounts/" stringByAppendingString:identifier];struct task *saved=current;current=DylixInit;struct fs_info *initial=DylixInit->fs;DylixInit->fs=fs_info_copy(initial);int code=SetRoot(self.mounts[key]);if(!code){generic_mkdirat(AT_PWD,"/mounts",0755);code=generic_mkdirat(AT_PWD,path.UTF8String,0555);}fs_info_release(DylixInit->fs);DylixInit->fs=initial;if(!code||code==_EEXIST){lock(&mounts_lock);code=do_mount(&ExternalFS,identifier.UTF8String,[self.mounts[key] stringByAppendingString:path].UTF8String,"",0);unlock(&mounts_lock);}current=saved;if(code<0){if(error)*error=ISHError(@"فشل تحميل الدليل للقراءة فقط");return NO;}[self.externalMounts addObject:token];return YES;}
#endif
- (void)attachDirectory:(NSString *)identifier session:(NSString *)session completion:(void (^)(NSString *,NSError *))completion{dispatch_async(self.queue,^{NSError *error=nil;NSString *path=nil;
#if DYLIX_HAS_ISH
 NSDictionary *entry=nil;for(NSDictionary *row in ZSTerminalDirectoryRegistry.entries)if([row[@"directoryGrant"] isEqual:identifier])entry=row;
 if(!entry||![entry[@"available"] boolValue])error=ISHError(@"انتهت صلاحية ترخيص الدليل، يرجى الاختيار مرة أخرى.");
 if(!error&&[self prepare:session error:&error]&&[self mountDirectory:identifier session:session error:&error]){path=[@"/mounts/" stringByAppendingString:identifier];NSString *setting=[@"DylixDirectoryMounts-" stringByAppendingString:SessionKey(session)];NSMutableArray *ids=[[NSUserDefaults.standardUserDefaults arrayForKey:setting] mutableCopy]?:[NSMutableArray new];if(![ids containsObject:identifier])[ids addObject:identifier];[NSUserDefaults.standardUserDefaults setObject:ids forKey:setting];}
#else
 error=ISHError(@"هذا البناء لا يحتوي على iSH");
#endif
 Main(^{completion(error?nil:path,error);});});}
- (void)prepareSession:(NSString *)session completion:(void (^)(NSError *))completion{dispatch_async(self.queue,^{NSError *e=nil;[self prepare:session error:&e];Main(^{completion(e);});});}
- (void)retainToolProcess:(NSString *)processID{dispatch_async(self.queue,^{DylixISHJob *job=self.processJobs[processID];if(job)job.toolInstall=YES;});}
- (void)autoInstallForSession:(NSString *)session{
 NSString *key=ToolKey(session);
 for(NSString *operation in self.toolOperations)if([operation hasPrefix:key]&&[@[@"checking",@"downloading",@"installing",@"uninstalling"] containsObject:self.toolOperations[operation][@"state"]])return;
 for(NSString *identifier in @[@"developer-tools",@"reverse-tools"]){BOOL developer=[identifier isEqual:@"developer-tools"];NSString *preference=developer?@"DylixISHDeveloperToolsAutoload":@"DylixISHReverseToolsAutoload";NSMutableSet *seen=developer?self.autoDeveloperSessions:self.autoReverseSessions;
 if(![NSUserDefaults.standardUserDefaults boolForKey:preference]||[seen containsObject:key]||[self.toolOperations[[key stringByAppendingString:identifier]][@"state"] isEqual:@"failed"])continue;
 [seen addObject:key];if([self toolInstalledOnQueue:identifier session:session])continue;
 [self installToolResource:identifier session:session completion:^(NSDictionary *result,NSError *error){if(error)dispatch_async(self.queue,^{[seen removeObject:key];[self autoInstallForSession:session];});}];return;
 }
 [self autoInstallPackages:session];
}
- (void)watchToolInstall:(NSString *)processID session:(NSString *)session defaultsKey:(NSString *)defaultsKey marker:(NSString *)marker deadline:(NSTimeInterval)deadline{
 dispatch_async(self.queue,^{
  DylixISHJob *job=self.processJobs[processID];
  if(job)[self watchToolJob:job defaultsKey:defaultsKey marker:marker deadline:deadline];
 });
}
- (void)watchToolJob:(DylixISHJob *)job defaultsKey:(NSString *)defaultsKey marker:(NSString *)marker deadline:(NSTimeInterval)deadline{
 // Retain the job while observing it: the public handle cache may evict it.
 if(!job.done&&NSProcessInfo.processInfo.systemUptime<deadline){
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,0.25*NSEC_PER_SEC),self.queue,^{[self watchToolJob:job defaultsKey:defaultsKey marker:marker deadline:deadline];});return;
 }
 if(!job.done){job.timedOut=YES;[self complete:job status:9 error:nil];}
 NSString *output=[[NSString alloc]initWithData:job.tail encoding:NSUTF8StringEncoding];
 BOOL success=job.exitStatus==0&&!job.cancelled&&!job.timedOut&&[output containsString:marker];
 NSMutableSet *installed=[defaultsKey isEqual:@"DylixISHDeveloperToolsAutoload"]?self.autoDeveloperSessions:self.autoReverseSessions;
 if(success){[installed addObject:ToolKey(job.session)];[NSUserDefaults.standardUserDefaults setBool:YES forKey:defaultsKey];}
 else [installed removeObject:ToolKey(job.session)]; // A failure in one session must not revoke another session's preference.
}
- (void)prepareSpool:(DylixISHJob *)job{
 if(!job.managed||job.spoolPath.length)return;
 NSString *base=[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"Dylix/TerminalOutput"];
 NSString *dir=[base stringByAppendingPathComponent:SessionKey(job.session)];
 if(![NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:nil])return;
 NSString *path=[dir stringByAppendingPathComponent:[job.processID stringByAppendingPathExtension:@"log"]];
 if([NSFileManager.defaultManager createFileAtPath:path contents:nil attributes:@{NSFilePosixPermissions:@0600}])job.spoolPath=path;
}
- (void)spool:(NSData *)data job:(DylixISHJob *)job{
 if(!data.length||!job.managed)return;[self prepareSpool:job];if(!job.spoolPath.length||job.spooledBytes>=64*1024*1024)return;
 NSUInteger length=MIN(data.length,(NSUInteger)(64*1024*1024-job.spooledBytes));NSFileHandle *handle=[NSFileHandle fileHandleForWritingAtPath:job.spoolPath];if(!handle)return;[handle seekToEndOfFile];[handle writeData:[data subdataWithRange:NSMakeRange(0,length)]];[handle closeFile];job.spooledBytes+=length;
}
- (void)flushOutput:(DylixISHJob *)job{
    if(!job.pendingOutput.length)return;NSData *data=[job.pendingOutput copy];[job.pendingOutput setLength:0];
    if(job.terminal){NSString *sid=job.session;Main(^{[NSNotificationCenter.defaultCenter postNotificationName:ZSTerminalISHTerminalOutput object:sid userInfo:@{@"data":data}];});}
    if(job.output){void (^cb)(NSData *)=job.output;Main(^{cb(data);});}
}
- (void)receive:(NSData *)data tty:(int)number{
    // Backpressure prevents a fast producer (e.g. yes) from filling the GCD queue.
    dispatch_sync(self.queue,^{
        DylixISHJob *job=nil;for(DylixISHJob *j in self.jobs.allValues)if(j.ttyNumber==number){job=j;break;}if(!job||job.done)return;
        // Persistent processes use a larger output ring than one-shot commands.
        NSUInteger limit=job.terminal?256*1024:job.managed?ProcessRingLimit():64*1024;
        [self spool:data job:job];job.totalBytes+=data.length;[job.tail appendData:data];if(job.tail.length>limit){[job.tail replaceBytesInRange:NSMakeRange(0,job.tail.length-limit) withBytes:NULL length:0];job.truncated=YES;}
        if(job.terminal)self.replays[job.key]=job.tail;
        if(job.terminal||job.output){
            if(!job.pendingOutput)job.pendingOutput=[NSMutableData new];[job.pendingOutput appendData:data];
            NSUInteger pendingLimit=job.managed?MIN(256*1024,ProcessRingLimit()):64*1024;
            if(job.pendingOutput.length>pendingLimit){[job.pendingOutput replaceBytesInRange:NSMakeRange(0,job.pendingOutput.length-pendingLimit) withBytes:NULL length:0];job.truncated=YES;}
            if(!job.flushScheduled){job.flushScheduled=YES;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,50*NSEC_PER_MSEC),self.queue,^{job.flushScheduled=NO;[self flushOutput:job];});}
        }
    });
}
- (void)drainStdio:(DylixISHJob *)job{int fds[2]={job.rawOut,job.rawErr};for(int i=0;i<2;i++){int fd=fds[i];if(fd<0)continue;char buf[8192];ssize_t n;while((n=read(fd,buf,sizeof(buf)))>0){NSData *d=[NSData dataWithBytes:buf length:(NSUInteger)n];if(i==0)[job.rawBuffer appendData:d];else[job.rawErrors appendData:d];}}}
- (void)complete:(DylixISHJob *)job status:(int)status error:(NSError *)error{
    if(job.done)return;job.environment=nil;if(job.raw){[self drainStdio:job];if(job.rawIn>=0){close(job.rawIn);job.rawIn=-1;}}[self flushOutput:job];job.done=YES;[self kill:job];job.exitStatus=(status&127)?128+(status&127):(status>>8)&255;job.finishedAt=NSProcessInfo.processInfo.systemUptime;[job.listeners removeAllObjects];[self.jobs removeObjectForKey:@(job.pid)];
#if DYLIX_HAS_ISH
    if(job.workingFS){fs_info_release(job.workingFS);job.workingFS=NULL;}
    if(job.nativeTTY){lock(&ttys_lock);tty_release(job.nativeTTY);unlock(&ttys_lock);job.nativeTTY=NULL;}
#endif

    if(job.terminal&&self.terminals[job.key]==job){[self.terminals removeObjectForKey:job.key];[self setState:@"تم الخروج من المحطة ويمكن إعادة فتحها" session:job.session];}
    NSString *text=[[NSString alloc]initWithData:job.tail encoding:NSUTF8StringEncoding];
    if(!text&&job.truncated)for(NSUInteger skip=1;skip<=3&&skip<job.tail.length;skip++){text=[[NSString alloc]initWithData:[job.tail subdataWithRange:NSMakeRange(skip,job.tail.length-skip)] encoding:NSUTF8StringEncoding];if(text)break;}
    if(!text){text=[[NSString alloc]initWithData:job.tail encoding:NSISOLatin1StringEncoding]?:@"";}
    NSDictionary *result=@{@"exit_code":@((status&127)?128+(status&127):(status>>8)&255),@"output":text,@"truncated":@(job.truncated),@"cancelled":@(job.cancelled),@"timed_out":@(job.timedOut),@"duration":@(NSProcessInfo.processInfo.systemUptime-job.start),@"environment":@"isolated_alpine_linux",@"project_modified":@NO};
    if(job.managed){[self saveProcessHistory:job.session];[self pruneProcessJobsOnQueue:job.session];}
    if(!job.terminal)[self setState:job.cancelled?@"تم إلغاء الطلب":job.timedOut?@"مهلة الأمر":@"انتهى الأمر" session:job.session];
    void (^cb)(NSDictionary *,NSError *)=job.completion;job.completion=nil;job.output=nil;if(cb)Main(^{cb(result,error);});
}
- (void)exited:(int)pid status:(int)status{dispatch_async(self.queue,^{DylixISHJob *job=self.jobs[@(pid)];if(job)[self complete:job status:status error:nil];
#if DYLIX_HAS_ISH
    struct task *saved=current;current=DylixInit;sys_wait4(pid,0,1,0);current=saved;
#endif
});}
- (void)startJob:(DylixISHJob *)job columns:(int)cols rows:(int)rows error:(NSError **)error{
#if DYLIX_HAS_ISH
    struct task *saved=current;current=DylixInit;MemoryStatus();int e=become_new_init_child();
    if(e<0){current=saved;if(error)*error=ISHError(@"غير قادر على إنشاء عملية Linux");return;}
    struct task *task=current;job.pid=task->pid;job.context=((uint64_t)arc4random()<<32)|arc4random();if(!job.context)job.context=1;task->group->fs_context=job.context;
    e=SetRoot(self.mounts[job.key]);
    struct tty *tty=NULL;
    if(!e&&!job.raw){tty=pty_open_fake(&DylixPTY);if(IS_ERR(tty)){e=(int)PTR_ERR(tty);tty=NULL;}}
    if(!e&&!job.raw){job.nativeTTY=tty;job.ttyNumber=tty->num;tty_set_winsize(tty,(struct winsize_){.row=MAX(1,MIN(rows,300)),.col=MAX(20,MIN(cols,500))});NSString *file=[NSString stringWithFormat:@"/dev/pts/%d",tty->num];e=create_stdio(file.UTF8String,TTY_PSEUDO_SLAVE_MAJOR,tty->num);}
    if(!e&&job.raw){for(int i=0;i<3;i++)sys_close(i);for(int i=0;i<3&&!e;i++){int pair[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,pair)<0){e=-5;break;}int host=pair[0],guest=pair[1],one=1;setsockopt(host,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one));setsockopt(guest,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one));fcntl(host,F_SETFL,O_NONBLOCK);if(i==0)job.rawIn=host;else if(i==1)job.rawOut=host;else job.rawErr=host;struct fd *fd=adhoc_fd_create(&RawOps);if(!fd){close(guest);e=-12;break;}fd->real_fd=guest;fd->type=S_IFIFO;fd->stat.mode=S_IFIFO|0600;fd->stat.blksize=4096;fd->flags=i==0?O_RDONLY_:O_WRONLY_;int index=f_install(fd,0);if(index!=i){e=-5;break;}}}
    if(!e){NSString *projectRoot=self.projectRoots[job.key],*cwd=projectRoot.length?[@"/workspace/projects/" stringByAppendingString:SessionKey(projectRoot)]:[@"/workspace/sessions/" stringByAppendingString:job.key];struct fd *pwd=generic_open(cwd.UTF8String,O_RDONLY_,0);if(!IS_ERR(pwd))fs_chdir(task->fs,pwd);
        NSMutableArray *variables=[@[@"ZENITH_TERMINAL_ENVIRONMENT=shared",@"HOME=/root",@"PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",@"TERM=xterm-256color",@"LANG=C.UTF-8",@"PS1=\\u@\\h:\\w \\$ "] mutableCopy];for(NSString *key in job.environment)[variables addObject:[key stringByAppendingFormat:@"=%@",job.environment[key]]];NSData *env=ArgBuffer(variables);
        NSArray *argv=job.raw?[@[job.executable] arrayByAddingObjectsFromArray:job.arguments]:job.terminal?@[@"/bin/sh",@"-i"]:@[@"/bin/sh",@"-c",job.command];NSData *arguments=ArgBuffer(argv);
        e=do_execve(job.raw?job.executable.UTF8String:"/bin/sh",(int)argv.count,arguments.bytes,env.bytes);
    }
    if(e<0){if(job.raw){for(int fdIndex=0;fdIndex<3;fdIndex++){int rawFD=fdIndex==0?job.rawIn:fdIndex==1?job.rawOut:job.rawErr;if(rawFD>=0)close(rawFD);}job.rawIn=job.rawOut=job.rawErr=-1;}if(job.nativeTTY){lock(&ttys_lock);tty_release(job.nativeTTY);unlock(&ttys_lock);job.nativeTTY=NULL;}DiscardUnstartedTask(task);current=saved;if(error)*error=ISHError([NSString stringWithFormat:@"فشل بدء تشغيل Linux Shell (%d)",e]);return;}
    job.start=NSProcessInfo.processInfo.systemUptime;job.listeners=[NSMutableDictionary new];self.jobs[@(job.pid)]=job;
    if(job.terminal)self.terminals[job.key]=job;
    if(job.managed)self.processJobs[job.processID]=job;
    job.workingFS=task->fs;if(job.workingFS)job.workingFS->refcount++;
    e=task_start(task);if(e<0){[self.jobs removeObjectForKey:@(job.pid)];if(job.managed)[self.processJobs removeObjectForKey:job.processID];if(job.terminal)[self.terminals removeObjectForKey:job.key];if(job.nativeTTY){lock(&ttys_lock);tty_release(job.nativeTTY);unlock(&ttys_lock);job.nativeTTY=NULL;}DiscardUnstartedTask(task);if(job.raw){if(job.rawIn>=0)close(job.rawIn);if(job.rawOut>=0)close(job.rawOut);if(job.rawErr>=0)close(job.rawErr);job.rawIn=job.rawOut=job.rawErr=-1;}if(error)*error=ISHError(@"غير قادر على بدء مؤشر ترابط تنفيذ Linux");}current=saved;
#endif
}
- (void)execute:(NSString *)command session:(NSString *)session timeout:(NSTimeInterval)timeout output:(void (^)(NSData *))output completion:(void (^)(NSDictionary *,NSError *))completion{
    dispatch_async(self.queue,^{NSError *e=nil;
        if(![command isKindOfClass:NSString.class]||!command.length||[command lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>64*1024||[command rangeOfString:[NSString stringWithFormat:@"%C",(unichar)0]].location!=NSNotFound){Main(^{completion(nil,ISHError(@"الأمر فارغ أو يحتوي على أحرف فارغة أو يتجاوز 64 كيلو بايت"));});return;}
        if(![self prepare:session error:&e]){Main(^{completion(nil,e);});return;}
        NSUInteger active=0;for(DylixISHJob *j in self.jobs.allValues)if(!j.terminal)active++;if(active>=ProcessConcurrencyLimit()){Main(^{completion(nil,ISHError([NSString stringWithFormat:@"مهام %lu Linux قيد التشغيل بالفعل، يرجى الانتظار أو الإلغاء والمحاولة مرة أخرى.",(unsigned long)ProcessConcurrencyLimit()]));});return;}
        DylixISHJob *job=[DylixISHJob new];job.session=session;job.key=SessionKey(session);job.tail=[NSMutableData new];job.command=command;job.output=output;job.completion=completion;
        [self startJob:job columns:100 rows:30 error:&e];if(e){Main(^{completion(nil,e);});return;}
        [self setState:@"تنفيذ الأمر" session:session];
        NSTimeInterval seconds=isfinite(timeout)?MAX(1,MIN(timeout,600)):120;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(seconds*NSEC_PER_SEC)),self.queue,^{if(job.done)return;job.timedOut=YES;[self kill:job];[self complete:job status:9 error:nil];});
    });
}
- (void)openTerminal:(NSString *)session columns:(int)columns rows:(int)rows completion:(void (^)(NSError *))completion{dispatch_async(self.queue,^{NSError *e=nil;if(![self prepare:session error:&e]){Main(^{completion(e);});return;}[self autoInstallForSession:session];NSString *key=SessionKey(session);if(!self.terminals[key]){DylixISHJob *j=[DylixISHJob new];j.session=session;j.key=key;j.tail=self.replays[key]?:[NSMutableData new];j.totalBytes=j.tail.length;j.terminal=YES;j.managed=YES;j.processID=NSUUID.UUID.UUIDString;[self startJob:j columns:columns rows:rows error:&e];if(!e)[self saveProcessHistory:session];}Main(^{completion(e);});});}
- (void)kill:(DylixISHJob *)job{
#if DYLIX_HAS_ISH
    uint64_t context=job.context;if(!context)return;
    // Never wait for a guest PID lock on the main/UI or runtime queue.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{lock(&pids_lock);for(int pid=2;pid<MAX_PID;pid++){struct task *t=pid_get_task(pid);if(t&&t->group&&t->group->fs_context==context)send_signal(t,SIGKILL_,SIGINFO_NIL);}unlock(&pids_lock);});
#endif
}
- (void)cancelCommands:(NSString *)session{dispatch_async(self.queue,^{for(DylixISHJob *j in self.jobs.allValues.copy)if(!j.terminal&&!j.toolInstall&&[j.session isEqual:session]){j.cancelled=YES;[self kill:j];[self complete:j status:9 error:nil];}});}
- (void)closeTerminal:(NSString *)session{dispatch_async(self.queue,^{DylixISHJob *j=self.terminals[SessionKey(session)];if(j){[self kill:j];[self complete:j status:9 error:nil];}});}
- (void)writeTerminal:(NSString *)session data:(NSData *)data{
#if DYLIX_HAS_ISH
    if(!data.length||data.length>64*1024)return;
    dispatch_async(self.queue,^{DylixISHJob *j=self.terminals[SessionKey(session)];if(!j)return;lock(&ttys_lock);struct tty *tty=DylixPTY.ttys?DylixPTY.ttys[j.ttyNumber]:NULL;if(tty)tty->refcount++;unlock(&ttys_lock);if(tty){dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{tty_input(tty,data.bytes,data.length,false);lock(&ttys_lock);tty_release(tty);unlock(&ttys_lock);});}});
#endif
}
- (void)resizeTerminal:(NSString *)session columns:(int)columns rows:(int)rows{
#if DYLIX_HAS_ISH
    dispatch_async(self.queue,^{DylixISHJob *j=self.terminals[SessionKey(session)];if(!j)return;lock(&ttys_lock);struct tty *tty=DylixPTY.ttys?DylixPTY.ttys[j.ttyNumber]:NULL;if(tty)tty->refcount++;unlock(&ttys_lock);if(tty){tty_set_winsize(tty,(struct winsize_){.row=MAX(1,MIN(rows,300)),.col=MAX(20,MIN(columns,500))});lock(&ttys_lock);tty_release(tty);unlock(&ttys_lock);}});
#endif
}
- (NSData *)terminalReplay:(NSString *)session{__block NSData *d;dispatch_sync(self.queue,^{d=[self.replays[SessionKey(session)] copy]?:NSData.data;});return d;}
- (NSDictionary *)status:(NSString *)session{__block NSDictionary *r;dispatch_sync(self.queue,^{NSString *key=SessionKey(session);r=@{@"available":@([self.class available]),@"booted":@(self.booted),@"sessionReady":@(self.mounts[key]!=nil),@"terminalRunning":@(self.terminals[key]!=nil),@"state":self.states[key]?:@"لم تبدأ بعد",@"hostShellFallback":@NO,@"liveProjectMount":@NO};});return r;}
- (void)importProjectCopy:(NSString *)root session:(NSString *)session completion:(void (^)(NSDictionary *,NSError *))completion{
 dispatch_async(self.queue,^{NSError *error=nil;
#if DYLIX_HAS_ISH
  NSFileManager *fm=NSFileManager.defaultManager;NSMutableArray *files=[NSMutableArray new];NSUInteger bytes=0,scanned=0,skipped=0;struct stat st;
  if(!root.length||![root isEqual:root.stringByStandardizingPath.stringByResolvingSymlinksInPath]||lstat(root.fileSystemRepresentation,&st)||!S_ISDIR(st.st_mode))error=ISHError(@"دليل المشروع غير صالح أو يحتوي على رابط رمزي");
  NSSet *extensions=[NSSet setWithArray:@[@"m",@"mm",@"c",@"cpp",@"h",@"hpp",@"xm",@"x",@"xi",@"xmi",@"pch",@"json",@"plist",@"md",@"txt",@"mk"]];
  NSDirectoryEnumerator *walk=error?nil:[fm enumeratorAtPath:root];
  for(NSString *relative in walk){if(++scanned>1000||relative.pathComponents.count>24){error=ISHError(@"يتجاوز تعداد نسخة المشروع 1000 عنصر أو 24 طبقة، يرجى استخدام استيراد الملف المحدد بدلاً من ذلك.");break;}
   NSString *name=relative.lastPathComponent,*path=[root stringByAppendingPathComponent:relative];
   if([name hasPrefix:@"."]||[name.lowercaseString hasPrefix:@"build"]||[@[@"node_modules",@"packages",@"vendor",@"deriveddata"] containsObject:name.lowercaseString]){[walk skipDescendants];skipped++;continue;}
   if(lstat(path.fileSystemRepresentation,&st)){error=ISHError(@"فشل في قراءة قائمة نسخ المشروع");break;}if(S_ISLNK(st.st_mode)){[walk skipDescendants];skipped++;continue;}if(S_ISDIR(st.st_mode))continue;
   if(!S_ISREG(st.st_mode)||(![extensions containsObject:name.pathExtension.lowercaseString]&&![@[@"Makefile",@"control"] containsObject:name])){skipped++;continue;}
   path=ZSTerminalSafePath(root,relative,NO,&error);if(!path)break;
   if(st.st_size>256*1024||files.count>=24||bytes+(NSUInteger)st.st_size>1024*1024){error=ISHError(@"تتجاوز النسخة النصية للمشروع 24 ملفًا، أو 256 كيلو بايت لكل ملف، أو إجمالي 1 ميجابايت، يرجى الاستيراد باستخدام الملفات المحددة بدلاً من ذلك.");break;}
   NSData *data=[NSData dataWithContentsOfFile:path options:0 error:&error];NSString *text=data?[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding]:nil;
   if(!data)break;if(!text||[text rangeOfString:[NSString stringWithFormat:@"%C",(unichar)0]].location!=NSNotFound){skipped++;continue;}if(ZSTerminalContainsSecret(text)){error=ISHError(@"يحتوي نص المشروع على مفتاح مشتبه به، وتم إيقاف النسخة الدفعية بالكامل؛ يرجى تحديد كود المصدر بدون بيانات الاعتماد بشكل منفصل.");break;}
   if(data.length>256*1024||bytes+data.length>1024*1024){error=ISHError(@"نما ملف المشروع أثناء النسخ، وتوقف.");break;}bytes+=data.length;[files addObject:@{@"path":relative,@"data":data}];
  }
  if(!error&&!files.count)error=ISHError(@"لا يوجد مصدر UTF-8 أو ملف تكوين مطابق للنطاق.");
  if(!error){self.projectRoots[SessionKey(session)]=root;if(![self prepare:session error:&error]){} }
  NSString *destination=[NSString stringWithFormat:@"/workspace/projects/%@/source-%@",SessionKey(root),NSUUID.UUID.UUIDString];NSMutableArray *created=[NSMutableArray new];
  if(!error){struct task *saved=current;current=DylixInit;struct fs_info *initial=DylixInit->fs;DylixInit->fs=fs_info_copy(initial);int e=SetRoot(self.mounts[SessionKey(session)]);
   if(e<0||!GuestPath(destination,YES,&error)||generic_mkdirat(AT_PWD,destination.UTF8String,0700)<0)error=error?:ISHError(@"غير قادر على إنشاء دليل نسخة المشروع");else[created addObject:@{@"path":destination,@"directory":@YES}];
   NSMutableSet *directories=[NSMutableSet setWithObject:destination];
   for(NSDictionary *file in files){if(error)break;NSString *target=[destination stringByAppendingPathComponent:file[@"path"]],*parent=target.stringByDeletingLastPathComponent;NSMutableArray *parents=[NSMutableArray new];while(![directories containsObject:parent]){[parents insertObject:parent atIndex:0];parent=parent.stringByDeletingLastPathComponent;}
    for(NSString *directory in parents){if(generic_mkdirat(AT_PWD,directory.UTF8String,0700)<0){error=ISHError(@"فشل في إنشاء دليل فرعي للتعليمات البرمجية المصدر");break;}[directories addObject:directory];[created addObject:@{@"path":directory,@"directory":@YES}];}if(error)break;
    struct fd *out=generic_open(target.UTF8String,O_WRONLY_|O_CREAT_|O_EXCL_|O_NOFOLLOW_,0600);if(IS_ERR(out)){error=ISHError(@"فشل في إنشاء نسخة من التعليمات البرمجية المصدر");break;}[created addObject:@{@"path":target,@"directory":@NO}];NSData *data=file[@"data"];NSUInteger at=0;while(at<data.length){ssize_t n=out->ops->write(out,(const char *)data.bytes+at,data.length-at);if(n<=0){error=ISHError(@"فشل في كتابة نسخة التعليمات البرمجية المصدر");break;}at+=n;}fd_close(out);
   }
   if(error)for(NSDictionary *row in created.reverseObjectEnumerator){if([row[@"directory"] boolValue])generic_rmdirat(AT_PWD,[row[@"path"] UTF8String]);else generic_unlinkat(AT_PWD,[row[@"path"] UTF8String]);}
   fs_info_release(DylixInit->fs);DylixInit->fs=initial;current=saved;
  }
  Main(^{completion(error?nil:@{@"path":destination,@"files":@(files.count),@"bytes":@(bytes),@"skipped":@(skipped),@"originalModified":@NO},error);});
#else
  Main(^{completion(nil,ISHError(@"لا يحتوي هذا الإصدار على وقت تشغيل iSH"));});
#endif
 });
}
- (void)importFile:(NSURL *)file name:(NSString *)name session:(NSString *)session completion:(void (^)(NSDictionary *,NSError *))completion{
    dispatch_async(self.queue,^{NSError *e=nil;
        NSString *safe=name.lastPathComponent;if(!safe.length||[safe isEqual:@"."]||[safe isEqual:@".."]||[safe containsString:@"/"]||[safe containsString:@"\\"]){Main(^{completion(nil,ISHError(@"اسم الملف غير صالح"));});return;}
        if(!file.isFileURL){Main(^{completion(nil,ISHError(@"يمكن استيراد النسخ المحلية فقط من الملفات"));});return;}
        int source=open(file.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_CLOEXEC);
        struct stat attr;
        if(source<0){Main(^{completion(nil,ISHError(@"غير قادر على فتح الملف، الرابط الرمزي لا يسمح بالاستيراد"));});return;}
        if(fstat(source,&attr)||!S_ISREG(attr.st_mode)||attr.st_size>4LL*1024*1024*1024){close(source);Main(^{completion(nil,ISHError(@"يُسمح باستيراد الملفات العادية فقط، ولا يتجاوز حجم الملف الواحد 4 جيجا بايت."));});return;}
        if(![self prepare:session error:&e]){close(source);Main(^{completion(nil,e);});return;}
#if DYLIX_HAS_ISH
        struct task *saved=current;current=DylixInit;struct fs_info *initFS=DylixInit->fs;DylixInit->fs=fs_info_copy(initFS);
        int rootError=SetRoot(self.mounts[SessionKey(session)]);
        NSString *path=[@"/workspace/imports/" stringByAppendingString:[NSUUID.UUID.UUIDString stringByAppendingFormat:@"-%@",safe]];
        struct fd *fd=rootError<0?ERR_PTR(rootError):generic_open(path.UTF8String,O_WRONLY_|O_CREAT_|O_EXCL_,0600);
        uint64_t total=0;
        if(IS_ERR(fd))e=ISHError(@"غير قادر على إنشاء ملف الحماية");else{
            uint8_t buffer[65536];ssize_t n;
            while((n=read(source,buffer,sizeof(buffer)))!=0){
                if(n<0){if(errno==EINTR)continue;e=ISHError(@"فشل في قراءة ملف الاستيراد");break;}
                total+=n;if(total>4ULL*1024*1024*1024){e=ISHError(@"ينمو الملف أثناء النسخ ويتجاوز 4 جيجا بايت");break;}
                ssize_t at=0;while(at<n){ssize_t written=fd->ops->write(fd,buffer+at,n-at);if(written<=0){e=ISHError(@"فشلت الكتابة في وضع الحماية، ربما لا توجد مساحة تخزين كافية.");break;}at+=written;}if(e)break;
            }
            fd_close(fd);if(e)generic_unlinkat(AT_PWD,path.UTF8String);
        }
        close(source);fs_info_release(DylixInit->fs);DylixInit->fs=initFS;current=saved;
        Main(^{completion(e?nil:@{@"path":path,@"bytes":@(total),@"copied":@YES,@"originalModified":@NO},e);});
#else
        close(source);Main(^{completion(nil,ISHError(@"لا يحتوي هذا الإصدار على وقت تشغيل iSH"));});
#endif
    });
}
- (void)exportFile:(NSString *)path session:(NSString *)session completion:(void (^)(NSDictionary *,NSError *))completion{
 dispatch_async(self.queue,^{NSError *e=nil;
  NSString *name=[path isKindOfClass:NSString.class]?path.lastPathComponent:nil;
  if(![path isKindOfClass:NSString.class]||!path.isAbsolutePath||[path lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>4096||[path.pathComponents containsObject:@".."]||!name.length||[name isEqual:@".dylix-export.plist"]||[path rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound){Main(^{completion(nil,ISHError(@"الرجاء إدخال المسار المطلق للملف العادي في وضع الحماية. لا يتم دعم الدلائل أو المسارات خارج الحدود."));});return;}
  if(![self prepare:session error:&e]){Main(^{completion(nil,e);});return;}
#if DYLIX_HAS_ISH
  struct task *saved=current;current=DylixInit;struct fs_info *initFS=DylixInit->fs;DylixInit->fs=fs_info_copy(initFS);
  int rootError=SetRoot(self.mounts[SessionKey(session)]);
  struct statbuf st={0};struct fd *input=NULL;
  if(rootError<0||generic_statat(AT_PWD,path.UTF8String,&st,false)<0||!S_ISREG(st.mode)||st.size>1024ULL*1024*1024)e=ISHError(@"يمكن تصدير فقط الملفات العادية الموجودة في وضع الحماية والتي يصل حجمها إلى 1 جيجا بايت، ولن يتم اتباع الروابط الرمزية");
  if(!e){input=generic_open(path.UTF8String,O_RDONLY_|O_NONBLOCK_|O_NOFOLLOW_,0);if(IS_ERR(input)){input=NULL;e=ISHError(@"غير قادر على قراءة ملف الحماية");}else if(!S_ISREG(input->type)){fd_close(input);input=NULL;e=ISHError(@"تم تغيير نوع ملف Sandbox");}}
  NSString *identifier=NSUUID.UUID.UUIDString;
  NSString *root=[[[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject.stringByResolvingSymlinksInPath stringByAppendingPathComponent:@"DylixLinuxExports"] stringByAppendingPathComponent:identifier] copy];
  uint64_t total=0;int output=-1;
  if(!e&&![NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&e]){}
  if(!e&&![root.stringByResolvingSymlinksInPath isEqual:root])e=ISHError(@"يحتوي دليل التصدير على روابط رمزية لم يتم حفظها");
  if(!e){output=open([[root stringByAppendingPathComponent:name] fileSystemRepresentation],O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);if(output<0)e=ISHError(@"غير قادر على إنشاء نسخة تصدير أصلية");}
  if(!e){uint8_t bytes[65536];ssize_t n;while((n=input->ops->read(input,bytes,sizeof(bytes)))!=0){
    if(n<0){e=ISHError(@"فشل في قراءة ملف وضع الحماية");break;}total+=n;if(total>1024ULL*1024*1024){e=ISHError(@"ينمو الملف عند التصدير بما يتجاوز 1 جيجا بايت");break;}
    ssize_t at=0;while(at<n){ssize_t w=write(output,bytes+at,n-at);if(w<0&&errno==EINTR)continue;if(w<=0){e=ISHError(@"فشل التصدير، يرجى التحقق من مساحة التخزين");break;}at+=w;}if(e)break;
  }}
  if(output>=0){if(close(output)<0&&!e)e=ISHError(@"فشل حفظ نسخة التصدير");}if(input)fd_close(input);
  fs_info_release(DylixInit->fs);DylixInit->fs=initFS;current=saved;
  NSDictionary *metadata=@{@"session":session,@"name":name,@"bytes":@(total)};
  if(!e&&![metadata writeToFile:[root stringByAppendingPathComponent:@".dylix-export.plist"] atomically:YES])e=ISHError(@"فشل حفظ فهرس التصدير");
  if(e)[NSFileManager.defaultManager removeItemAtPath:root error:nil];
  NSDictionary *result=e?nil:@{@"export_id":identifier,@"name":name,@"bytes":@(total),@"copied":@YES,@"originalModified":@NO};Main(^{completion(result,e);});
#else
  Main(^{completion(nil,ISHError(@"لا يحتوي هذا الإصدار على وقت تشغيل iSH"));});
#endif
 });
}
- (void)fileOperation:(NSString *)operation path:(NSString *)path arguments:(NSDictionary *)args session:(NSString *)session completion:(void (^)(NSDictionary *,NSError *))completion{
 dispatch_async(self.queue,^{NSError *error=nil;NSDictionary *result=nil;
  if(![path isKindOfClass:NSString.class]||!path.isAbsolutePath||path.length>4096||[path.pathComponents containsObject:@".."]||[path rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound||![@[@"list",@"read",@"write",@"mkdir",@"copy",@"move",@"rename",@"search",@"tree",@"probe",@"read_range"] containsObject:operation]){Main(^{completion(nil,ISHError(@"عملية الملف أو المسار غير صالح"));});return;}
  if(![self prepare:session error:&error]){Main(^{completion(nil,error);});return;}
#if DYLIX_HAS_ISH
  struct task *saved=current;current=DylixInit;struct fs_info *initial=DylixInit->fs;DylixInit->fs=fs_info_copy(initial);int rootError=SetRoot(self.mounts[SessionKey(session)]);
  // Reject symlinks in every existing component, including intermediate directories.
  NSString *prefix=@"";struct statbuf st={0};if(rootError<0)error=ISHError(@"غير قادر على فتح وضع الحماية الحالي");
  for(NSString *part in [operation isEqual:@"probe"]?@[]:path.pathComponents){if([part isEqual:@"/"]||[part isEqual:@"."])continue;prefix=[prefix stringByAppendingFormat:@"/%@",part];int e=generic_statat(AT_PWD,prefix.UTF8String,&st,false);if(e<0){if([prefix isEqual:path.stringByStandardizingPath]&&[@[@"write",@"mkdir"] containsObject:operation])break;error=ISHError(@"المسار غير موجود أو غير قابل للقراءة");break;}if(S_ISLNK(st.mode)){error=ISHError(@"تصفح الملفات لا يتبع الروابط الرمزية");break;}}
  if(!error&&[operation isEqual:@"probe"]){int e=generic_statat(AT_PWD,path.UTF8String,&st,true);result=@{@"path":path,@"exists":@(e==0),@"executable":@(e==0&&S_ISREG(st.mode)&&(st.mode&0111)),@"directory":@(e==0&&S_ISDIR(st.mode))};}
  else if(!error&&[operation isEqual:@"read_range"]){uint64_t offset=[args[@"offset"] unsignedLongLongValue];NSUInteger max=MIN(16384,MAX(1,args[@"max_bytes"]?[args[@"max_bytes"] unsignedIntegerValue]:16384));struct fd *fd=generic_open(path.UTF8String,O_RDONLY_|O_NOFOLLOW_|O_NONBLOCK_,0);if(IS_ERR(fd)||!S_ISREG(fd->type)){if(!IS_ERR(fd))fd_close(fd);error=ISHError(@"يدعم الترحيل الملفات العادية فقط");}else if(offset>(uint64_t)st.size||offset>INT64_MAX||!fd->ops->lseek||fd->ops->lseek(fd,(off_t_)offset,SEEK_SET)<0){fd_close(fd);error=ISHError(@"قراءة الإزاحة خارج نطاق الملف");}else{uint8_t bytes[16384];ssize_t count=fd->ops->read(fd,bytes,max);fd_close(fd);if(count<0)error=ISHError(@"فشلت قراءة الصفحة");else{NSData *data=[NSData dataWithBytes:bytes length:count];NSString *text=[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding];if(!text)for(NSUInteger skip=1;skip<=3&&skip<(NSUInteger)count;skip++){text=[[NSString alloc]initWithBytes:bytes length:count-skip encoding:NSUTF8StringEncoding];if(text){count-=skip;break;}}if(!text&&count)error=ISHError(@"النطاق المحدد ليس UTF-8 أو أن الإزاحة مقطوعة إلى أحرف. يمكن تصدير الملفات الثنائية.");else result=@{@"path":path,@"content":text?:@"",@"bytes_read":@(count),@"offset":@(offset),@"next_offset":@(offset+count),@"hasMore":@(offset+count<(uint64_t)st.size),@"total_bytes":@(st.size),@"project_modified":@NO};}}}
  else if(!error&&[@[@"copy",@"move",@"rename",@"search",@"tree"] containsObject:operation]){result=GuestAdvanced(operation,path,args,&error);}
  else if(!error&&[operation isEqual:@"mkdir"]){if(generic_mkdirat(AT_PWD,path.UTF8String,0700)<0)error=ISHError(@"فشل إنشاء الدليل، ربما يكون موجودًا بالفعل");else result=@{@"path":path,@"created":@YES};}
  else if(!error&&[operation isEqual:@"list"]){
   struct fd *dir=generic_open(path.UTF8String,O_RDONLY_|O_DIRECTORY_|O_NOFOLLOW_,0);
   if(IS_ERR(dir))error=ISHError(@"غير قادر على قراءة الدليل");else{NSMutableArray *items=[NSMutableArray new];struct dir_entry entry;int e=0;BOOL truncated=NO;
    while((e=dir->ops->readdir(dir,&entry))>0){NSString *name=[NSString stringWithUTF8String:entry.name];if(!name||[name isEqual:@"."]||[name isEqual:@".."])continue;if(items.count>=2000){truncated=YES;break;}NSString *full=[path stringByAppendingPathComponent:name];struct statbuf s={0};if(generic_statat(AT_PWD,full.UTF8String,&s,false)<0)continue;[items addObject:@{@"name":name,@"path":full,@"kind":S_ISLNK(s.mode)?@"symlink":S_ISDIR(s.mode)?@"directory":S_ISREG(s.mode)?@"file":@"special",@"bytes":@(s.size)}];}
    fd_close(dir);if(e<0)error=ISHError(@"فشلت قراءة الدليل");else{[items sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){BOOL ad=[a[@"kind"] isEqual:@"directory"],bd=[b[@"kind"] isEqual:@"directory"];return ad!=bd?(ad?NSOrderedAscending:NSOrderedDescending):[a[@"name"] localizedStandardCompare:b[@"name"]];}];result=@{@"path":path,@"items":items,@"truncated":@(truncated)};}
   }
  }else if(!error){
   BOOL write=[operation isEqual:@"write"];struct fd *fd=generic_open(path.UTF8String,O_RDONLY_|O_NOFOLLOW_|O_NONBLOCK_,0);BOOL exists=!IS_ERR(fd);NSMutableData *data=[NSMutableData new];
   if(exists){if(!S_ISREG(fd->type))error=ISHError(@"يدعم فقط ملفات UTF-8 العادية");else{uint8_t buf[16384];ssize_t n;while((n=fd->ops->read(fd,buf,sizeof(buf)))>0){[data appendBytes:buf length:n];if(data.length>256*1024){error=ISHError(@"تقتصر معاينة النص وتحريره على 256 كيلو بايت ويمكن تصديره للمشاركة بدلاً من ذلك");break;}}if(n<0)error=ISHError(@"فشل في قراءة الملف");}fd_close(fd);}else if(!write)error=ISHError(@"الملف غير موجود أو لا يمكن قراءته");
   NSString *text=error?nil:[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding];NSString *hash=ZSTerminalDigest(data);
   if(!error&&!text)error=ISHError(@"الملف ليس نص UTF-8 ويمكن تصديره ومشاركته مباشرة.");
   if(!error&&write){NSData *next=[args[@"content"] isKindOfClass:NSString.class]?[args[@"content"] dataUsingEncoding:NSUTF8StringEncoding]:nil;NSString *expected=exists?hash:@"missing";
    if(!next||next.length>256*1024||![args[@"sha256"] isEqual:expected])error=ISHError(@"تم تغيير الملف أو النص غير صالح. يرجى إعادة فتحه وتحريره.");
    else{NSString *temp=[path.stringByDeletingLastPathComponent stringByAppendingPathComponent:[@".dylix-edit-" stringByAppendingString:NSUUID.UUID.UUIDString]];struct fd *out=generic_open(temp.UTF8String,O_WRONLY_|O_CREAT_|O_EXCL_,0600);if(IS_ERR(out))error=ISHError(@"غير قادر على إنشاء ملف مؤقت");else{NSUInteger at=0;while(at<next.length){ssize_t n=out->ops->write(out,(const uint8_t *)next.bytes+at,next.length-at);if(n<=0){error=ISHError(@"فشلت الكتابة، وتم الاحتفاظ بالملف الأصلي");break;}at+=n;}fd_close(out);if(!error&&generic_renameat(AT_PWD,temp.UTF8String,AT_PWD,path.UTF8String)<0)error=ISHError(@"فشل الاستبدال الذري، وتم الاحتفاظ بالملف الأصلي");if(error)generic_unlinkat(AT_PWD,temp.UTF8String);else{hash=ZSTerminalDigest(next);data=[next mutableCopy];text=args[@"content"];}}}
   }
   if(!error)result=@{@"path":path,@"content":text,@"bytes":@(data.length),@"sha256":hash,@"project_modified":@NO};
  }
  fs_info_release(DylixInit->fs);DylixInit->fs=initial;current=saved;
#else
  error=ISHError(@"لا يحتوي هذا الإصدار على وقت تشغيل iSH");
#endif
  Main(^{completion(result,error);});
 });
}

// Process handles are opaque, scoped to a Dylix session and never host PIDs.
- (void)listener:(uint64_t)context fd:(int)fd port:(unsigned)port active:(BOOL)active{
 dispatch_async(self.queue,^{for(DylixISHJob *job in self.jobs.allValues)if(job.context==context){if(active)job.listeners[@(fd)]=@(port);else[job.listeners removeObjectForKey:@(fd)];break;}});
}
- (NSString *)processHistoryPath:(NSString *)session{
 NSString *root=[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"Dylix/iSH-process-history"];
 [NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:nil];
 return [root stringByAppendingPathComponent:[SessionKey(session) stringByAppendingPathExtension:@"plist"]];
}
- (NSDictionary *)processInfo:(DylixISHJob *)j{
 return @{@"process_id":j.processID,@"running":@(!j.done),@"state":j.done?(j.cancelled?@"cancelled":j.timedOut?@"timed_out":@"exited"):@"running",@"exit_code":j.done?@(j.exitStatus):NSNull.null,@"bytes_produced":@(j.totalBytes),@"earliest_offset":@(j.totalBytes-j.tail.length),@"output_ring_bytes":@(j.terminal?256*1024:ProcessRingLimit()),@"spool_bytes":@(j.spooledBytes),@"spool_available":@(j.spoolPath.length>0),@"ports":[[NSSet setWithArray:j.listeners.allValues].allObjects sortedArrayUsingSelector:@selector(compare:)],@"duration":@(MAX(0,(j.done?j.finishedAt:NSProcessInfo.processInfo.systemUptime)-j.start)),@"manual_terminal":@(j.terminal),@"restored_history":@NO};
}
- (void)saveProcessHistory:(NSString *)session{
 // Bounded status-only history: no commands, environment secrets, or auto replay.
 NSMutableDictionary *records=[NSMutableDictionary new];NSString *path=[self processHistoryPath:session];
 for(NSDictionary *old in [NSArray arrayWithContentsOfFile:path])if([old[@"process_id"] isKindOfClass:NSString.class])records[old[@"process_id"]]=old;
 for(DylixISHJob *j in self.processJobs.allValues)if([j.session isEqual:session]){NSMutableDictionary *row=[[self processInfo:j] mutableCopy];if(row[@"exit_code"]==NSNull.null)[row removeObjectForKey:@"exit_code"];row[@"recordedAt"]=@(NSDate.date.timeIntervalSince1970);records[j.processID]=row;}
 NSArray *rows=[records.allValues sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [b[@"recordedAt"] compare:a[@"recordedAt"]];}];
 if(rows.count>32)rows=[rows subarrayWithRange:NSMakeRange(0,32)];[rows writeToFile:path atomically:YES];
}
- (void)pruneProcessJobsOnQueue:(NSString *)session{
 // Bound completed handles across the App; active tasks are never evicted.
 NSMutableArray *finished=[NSMutableArray new];for(DylixISHJob *job in self.processJobs.allValues)if(job.done)[finished addObject:job];
 [finished sortUsingComparator:^NSComparisonResult(DylixISHJob *a,DylixISHJob *b){return [@(a.finishedAt) compare:@(b.finishedAt)];}];
 for(DylixISHJob *job in finished){if(self.processJobs.count<=32)break;if(job.spoolPath.length)[NSFileManager.defaultManager removeItemAtPath:job.spoolPath error:nil];[self.processJobs removeObjectForKey:job.processID];}
}
- (NSArray *)processesOnQueue:(NSString *)session{
 NSMutableArray *rows=[NSMutableArray new];NSMutableSet *ids=[NSMutableSet new];
 for(DylixISHJob *j in self.processJobs.allValues)if([j.session isEqual:session]){[rows addObject:[self processInfo:j]];[ids addObject:j.processID];}
 for(NSDictionary *old in [NSArray arrayWithContentsOfFile:[self processHistoryPath:session]])if(![ids containsObject:old[@"process_id"]]){NSMutableDictionary *row=[old mutableCopy];row[@"running"]=@NO;if([old[@"running"] boolValue])row[@"state"]=@"interrupted_by_app_restart";row[@"ports"]=@[];row[@"restored_history"]=@YES;[rows addObject:row];}
 return rows.count>32?[rows subarrayWithRange:NSMakeRange(0,32)]:rows;
}
- (NSArray *)processes:(NSString *)session{if(![session isKindOfClass:NSString.class]||!session.length)return @[];__block NSArray *rows;dispatch_sync(self.queue,^{rows=[self processesOnQueue:session];});return rows;}
- (void)writeJob:(DylixISHJob *)j data:(NSData *)data{
#if DYLIX_HAS_ISH
 if(j.done||!j.nativeTTY)return;lock(&ttys_lock);struct tty *tty=j.nativeTTY;tty->refcount++;unlock(&ttys_lock);
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{tty_input(tty,data.bytes,data.length,false);lock(&ttys_lock);tty_release(tty);unlock(&ttys_lock);});
#endif
}
- (NSDictionary *)readJob:(DylixISHJob *)job offset:(uint64_t)offset maximum:(NSUInteger)maximum{
 uint64_t first=job.totalBytes-job.tail.length,begin=MAX(first,MIN(offset,job.totalBytes)),missed=0;NSData *data=nil;
 if(offset<first&&offset<job.spooledBytes&&job.spoolPath.length){uint64_t available=MIN(first-offset,job.spooledBytes-offset);NSFileHandle *handle=[NSFileHandle fileHandleForReadingAtPath:job.spoolPath];NSError *error=nil;if(handle&&[handle seekToOffset:offset error:&error])data=[handle readDataUpToLength:MIN(maximum,(NSUInteger)available) error:&error];[handle closeAndReturnError:nil];if(data.length)begin=offset;else data=nil;}
 if(!data){if(offset<first)missed=first-offset;NSUInteger at=(NSUInteger)(begin-first),length=MIN(maximum,job.tail.length-at);data=[job.tail subdataWithRange:NSMakeRange(at,length)];}
 NSString *text=[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding];
 NSMutableDictionary *r=[[self processInfo:job] mutableCopy];r[@"offset"]=@(begin);r[@"next_offset"]=@(begin+data.length);r[@"missed_bytes"]=@(missed);r[@"encoding"]=text?@"utf8":@"base64";r[@"output"]=text?:[data base64EncodedStringWithOptions:0];r[@"has_more"]=@([r[@"next_offset"] unsignedLongLongValue]<job.totalBytes);return r;
}
- (void)pollRead:(DylixISHJob *)job offset:(uint64_t)offset maximum:(NSUInteger)maximum deadline:(NSTimeInterval)deadline completion:(void (^)(NSDictionary *,NSError *))completion{
 if(job.done||job.totalBytes>offset||NSProcessInfo.processInfo.systemUptime>=deadline){NSDictionary *r=[self readJob:job offset:offset maximum:maximum];Main(^{completion(r,nil);});return;}
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC),self.queue,^{[self pollRead:job offset:offset maximum:maximum deadline:deadline completion:completion];});
}
- (void)performProcess:(NSString *)operation arguments:(NSDictionary *)args session:(NSString *)session completion:(void (^)(NSDictionary *,NSError *))completion{
 dispatch_async(self.queue,^{NSError *error=nil;
  if(![session isKindOfClass:NSString.class]||!session.length){Main(^{completion(nil,ISHError(@"يجب أن تنتمي العملية إلى جلسة صالحة"));});return;}
  if([operation isEqual:@"list"]){NSArray *rows=[self processesOnQueue:session];Main(^{completion(@{@"processes":rows,@"appRestartResumesProcesses":@NO},nil);});return;}
  if([operation isEqual:@"start"]){
   NSString *command=args[@"command"];if(![command isKindOfClass:NSString.class]||!command.length||[command lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>65536||[command rangeOfString:[NSString stringWithFormat:@"%C",(unichar)0]].location!=NSNotFound){Main(^{completion(nil,ISHError(@"الأمر فارغ أو يحتوي على أحرف فارغة أو يتجاوز 64 كيلو بايت"));});return;}
   double seconds=args[@"timeout"]?[args[@"timeout"] doubleValue]:0;if(!isfinite(seconds)||seconds<0||seconds>86400){Main(^{completion(nil,ISHError(@"يجب أن تكون مهلة العملية من 0 إلى 86400 ثانية، ويعني 0 عدم تعيين مهلة"));});return;}
   if(![self prepare:session error:&error]){Main(^{completion(nil,error);});return;}[self autoInstallForSession:session];
   NSUInteger active=0;for(DylixISHJob *j in self.jobs.allValues)if(!j.terminal)active++;if(active>=ProcessConcurrencyLimit()){Main(^{completion(nil,ISHError([NSString stringWithFormat:@"مهام %lu Linux قيد التشغيل بالفعل، يرجى التوقف أو الانتظار أولاً",(unsigned long)ProcessConcurrencyLimit()]));});return;}
   // Keep at most 32 completed handles, while never evicting active processes.
   [self pruneProcessJobsOnQueue:session];
   DylixISHJob *job=[DylixISHJob new];job.session=session;job.key=SessionKey(session);job.processID=NSUUID.UUID.UUIDString;job.command=command;job.tail=[NSMutableData new];job.managed=YES;
   [self prepareSpool:job];
   [self startJob:job columns:args[@"columns"]?[args[@"columns"] intValue]:100 rows:args[@"rows"]?[args[@"rows"] intValue]:30 error:&error];if(error){Main(^{completion(nil,error);});return;}
   [self saveProcessHistory:session];NSDictionary *info=[self processInfo:job];Main(^{completion(info,nil);});[self setState:@"عملية تشغيل Linux في الخلفية" session:session];
   if(seconds>0)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(seconds*NSEC_PER_SEC)),self.queue,^{if(!job.done){job.timedOut=YES;[self kill:job];[self complete:job status:9 error:nil];}});return;
  }
  NSString *identifier=args[@"process_id"];DylixISHJob *job=[identifier isKindOfClass:NSString.class]?self.processJobs[identifier]:nil;
  if(!job||![job.session isEqual:session]){Main(^{completion(nil,ISHError(@"هذه العملية غير موجودة، أو تم إعادة تدويرها، أو لا تنتمي إلى الجلسة الحالية؛ يرجى إعادة إدراج العملية"));});return;}
  if([operation isEqual:@"read"]){
   uint64_t offset=[args[@"offset"] unsignedLongLongValue];NSUInteger maximum=args[@"max_bytes"]?[args[@"max_bytes"] unsignedIntegerValue]:8192;maximum=MAX(1,MIN(maximum,16384));double wait=MAX(0,MIN(10,[args[@"wait_seconds"] doubleValue]));
   [self pollRead:job offset:offset maximum:maximum deadline:NSProcessInfo.processInfo.systemUptime+wait completion:completion];return;
  }
  if([operation isEqual:@"stop"]){if(!job.done){job.cancelled=YES;[self kill:job];[self complete:job status:9 error:nil];}NSDictionary *result=[self processInfo:job];Main(^{completion(result,nil);});return;}
  if(job.done){Main(^{completion(nil,ISHError(@"انتهت العملية ولا يمكن متابعة الكتابة أو تغيير حجم النافذة"));});return;}
  if([operation isEqual:@"write"]){NSString *input=args[@"input"];NSData *data=[input isKindOfClass:NSString.class]?[input dataUsingEncoding:NSUTF8StringEncoding]:nil;if(!data||data.length>65536){Main(^{completion(nil,ISHError(@"يجب أن يكون الإدخال نص UTF-8 يصل إلى 64 كيلو بايت"));});return;}[self writeJob:job data:data];Main(^{completion(@{@"process_id":identifier,@"accepted_bytes":@(data.length),@"queuedToPTY":@YES},nil);});return;}
  if([operation isEqual:@"resize"]){
#if DYLIX_HAS_ISH
   if(job.nativeTTY)tty_set_winsize(job.nativeTTY,(struct winsize_){.row=MAX(1,MIN(300,[args[@"rows"] intValue])),.col=MAX(20,MIN(500,[args[@"columns"] intValue]))});
#endif
   Main(^{completion(@{@"process_id":identifier,@"resized":@YES},nil);});return;
  }
  Main(^{completion(nil,ISHError(@"عملية العملية هذه غير مدعومة"));});
 });
}
- (BOOL)ownsURLOnQueue:(NSURL *)url process:(NSString *)identifier session:(NSString *)session{
 if(![identifier isKindOfClass:NSString.class]||![session isKindOfClass:NSString.class]||![url isKindOfClass:NSURL.class])return NO;
 DylixISHJob *job=self.processJobs[identifier];return job&&!job.done&&[job.session isEqual:session]&&[url.scheme isEqual:@"http"]&&[url.host isEqual:@"127.0.0.1"]&&!url.user.length&&!url.password.length&&url.port.integerValue>0&&[job.listeners.allValues containsObject:url.port];
}
- (BOOL)ownsPreviewURL:(NSURL *)url process:(NSString *)identifier session:(NSString *)session{__block BOOL ok=NO;dispatch_sync(self.queue,^{ok=[self ownsURLOnQueue:url process:identifier session:session];});return ok;}
- (void)preview:(NSString *)identifier port:(NSInteger)port path:(NSString *)path session:(NSString *)session completion:(void (^)(NSDictionary *,NSError *))completion{
 dispatch_async(self.queue,^{DylixISHJob *job=[identifier isKindOfClass:NSString.class]?self.processJobs[identifier]:nil;
  NSInteger selected=port;if(selected==0&&job.listeners.count)selected=[job.listeners.allValues.firstObject integerValue];
  NSString *relative=[path isKindOfClass:NSString.class]&&path.length?path:@"/";
  NSURLComponents *parts=[NSURLComponents new];parts.scheme=@"http";parts.host=@"127.0.0.1";parts.port=@(selected);
  // A path is not a URL: reject authority changes, controls and query credentials.
  if(![relative hasPrefix:@"/"]||[relative hasPrefix:@"//"]||[relative rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound||relative.length>4096){Main(^{completion(nil,ISHError(@"الرجاء إدخال مسار المعاينة، مثل /index.html، وليس عنوان URL خارجي"));});return;}
  parts.percentEncodedPath=[relative stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];NSURL *url=parts.URL;
  if(![self ownsURLOnQueue:url process:identifier session:session]){Main(^{completion(nil,ISHError(@"لا تحتوي هذه العملية على منفذ استماع HTTP أصلي مطابق؛ الرجاء تشغيل الخادم أولاً، ثم قم بإدراج العملية لتأكيد المنافذ"));});return;}
  Main(^{completion(@{@"url":url.absoluteString,@"process_id":identifier,@"port":@(selected),@"local_only":@YES},nil);});
 });
}
#include "ZSTerminalISHToolResources.inc"
+ (BOOL)developerToolsAvailable{
 return [DXResourceStore entry:@"developer-tools"]!=nil||[NSBundle.mainBundle pathForResource:@"developer-tools" ofType:@"tar" inDirectory:@"iSH"]!=nil;
}
- (void)installDeveloperToolsArchive:(NSString *)path session:(NSString *)session completion:(void (^)(NSDictionary *,NSError *))completion{
 dispatch_async(self.queue,^{
  NSString *index=[NSBundle.mainBundle pathForResource:@"developer-tools" ofType:@"json" inDirectory:@"iSH"];
  NSData *manifestData=index?[NSData dataWithContentsOfFile:index]:nil;id parsed=manifestData?[NSJSONSerialization JSONObjectWithData:manifestData options:0 error:nil]:nil;NSDictionary *manifest=[parsed isKindOfClass:NSDictionary.class]?parsed:nil;
  NSData *archive=path?[NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil]:nil;
  if(!archive||![manifest[@"sha256"] isKindOfClass:NSString.class]||![ZSTerminalDigest(archive) isEqual:manifest[@"sha256"]]){Main(^{completion(nil,ISHError(@"مجموعة أدوات التطوير غير المتصلة بالإنترنت مفقودة أو فشل التحقق منها. الرجاء إعادة تثبيت النسخة الكاملة."));});return;}
  NSString *marker=[NSString stringWithContentsOfFile:[[ZSTerminalISHEnvironment.basePath stringByAppendingPathComponent:EnvironmentKey()] stringByAppendingPathComponent:@".dylix-rootfs-v1"] encoding:NSUTF8StringEncoding error:nil];if(marker.length&&![marker isEqual:RootfsSHA]){Main(^{completion(nil,ISHError(@"تم تكييف حزمة التطوير دون اتصال بالإنترنت فقط مع Alpine3.21؛ بالنسبة للإصدار الحالي، يرجى تثبيت python3 وpy3-pip وnodejs وnpm git والأدوات الأخرى من خلال مصدر APK الرسمي الموقّع في الجهاز، أو استعادة لقطة 3.21."));});return;}
  [self.autoDeveloperSessions addObject:ToolKey(session)];
  // apk verifies all official APKs; standalone guest ldid is covered by the
  // verified bundle archive and ships matching source/license in GuestTools.
  Main(^{[self importFile:[NSURL fileURLWithPath:path] name:@"developer-tools.tar" session:session completion:^(NSDictionary *r,NSError *e){
   if(!r){dispatch_async(self.queue,^{[self.autoDeveloperSessions removeObject:ToolKey(session)];});completion(nil,e);return;}NSString *quoted=[r[@"path"] stringByReplacingOccurrencesOfString:@"'" withString:@"'\"'\"'"];
   NSString *command=[NSString stringWithFormat:@"set -e; mkdir -p /opt/dylix-tools; tar -xf '%@' -C /opt/dylix-tools; apk --no-progress add --no-network --virtual .dylix-developer-tools /opt/dylix-tools/packages/*.apk; mkdir -p /usr/local/bin; cp /opt/dylix-tools/bin/ldid /usr/local/bin/ldid; chmod 755 /usr/local/bin/ldid; ln -sf /usr/bin/llvm-lipo /usr/local/bin/lipo; ln -sf /usr/bin/llvm-otool /usr/local/bin/otool; ln -sf /usr/bin/llvm-nm /usr/local/bin/nm; rm -f '%@'; python3 --version; node --version; npm --version; git --version; rm -rf /opt/dylix-tools/packages; printf '\\nDYLIX_DEVELOPER_TOOLS_INSTALLED\\n'",quoted,quoted];
   [self performProcess:@"start" arguments:@{@"command":command} session:session completion:^(NSDictionary *result,NSError *error){
    if(!error&&[result[@"process_id"] isKindOfClass:NSString.class])[self watchToolInstall:result[@"process_id"] session:session defaultsKey:@"DylixISHDeveloperToolsAutoload" marker:@"DYLIX_DEVELOPER_TOOLS_INSTALLED" deadline:NSProcessInfo.processInfo.systemUptime+600];
    if(error)dispatch_async(self.queue,^{[self.autoDeveloperSessions removeObject:ToolKey(session)];});
    completion(result,error);
   }];
  }];});
 });
}
+ (BOOL)reverseToolsAvailable{return [DXResourceStore entry:@"reverse-tools"]!=nil||[NSBundle.mainBundle pathForResource:@"reverse-tools" ofType:@"tar" inDirectory:@"iSH"]!=nil;}
- (void)installReverseToolsArchive:(NSString *)path session:(NSString *)session completion:(void (^)(NSDictionary *,NSError *))completion{
 dispatch_async(self.queue,^{NSString *index=[NSBundle.mainBundle pathForResource:@"reverse-tools" ofType:@"json" inDirectory:@"iSH"];NSData *data=path?[NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil]:nil;id parsed=index?[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:index]?:NSData.data options:0 error:nil]:nil;NSDictionary *manifest=[parsed isKindOfClass:NSDictionary.class]?parsed:nil;
  if(!data||![manifest[@"sha256"] isKindOfClass:NSString.class]||![ZSTerminalDigest(data) isEqual:manifest[@"sha256"]]){Main(^{completion(nil,ISHError(@"مجموعة أدوات الهندسة العكسية دون اتصال مفقودة أو أن التجزئة غير متطابقة"));});return;}
  [self.autoReverseSessions addObject:ToolKey(session)];
  Main(^{[self importFile:[NSURL fileURLWithPath:path] name:@"reverse-tools.tar" session:session completion:^(NSDictionary *r,NSError *e){if(!r){dispatch_async(self.queue,^{[self.autoReverseSessions removeObject:ToolKey(session)];});completion(nil,e);return;}NSString *quoted=[r[@"path"] stringByReplacingOccurrencesOfString:@"'" withString:@"'\"'\"'"];
   NSString *command=[NSString stringWithFormat:@"set -e; mkdir -p /opt/dylix-reverse-packages /opt/dylix-reverse; tar -xf '%@' -C /opt/dylix-reverse-packages; apk --no-progress --root /opt/dylix-reverse --initdb --keys-dir /etc/apk/keys --no-scripts add --no-network /opt/dylix-reverse-packages/packages/*.apk; rm -f '%@'; rm -rf /opt/dylix-reverse-packages; R2_PREFIX=/opt/dylix-reverse/usr /opt/dylix-reverse/lib/ld-musl-aarch64.so.1 --library-path /opt/dylix-reverse/lib:/opt/dylix-reverse/usr/lib /opt/dylix-reverse/usr/bin/radare2 -v; printf '\\nDYLIX_REVERSE_TOOLS_INSTALLED\\n'",quoted,quoted];[self performProcess:@"start" arguments:@{@"command":command,@"timeout":@300} session:session completion:^(NSDictionary *result,NSError *error){
    if(!error&&[result[@"process_id"] isKindOfClass:NSString.class])[self watchToolInstall:result[@"process_id"] session:session defaultsKey:@"DylixISHReverseToolsAutoload" marker:@"DYLIX_REVERSE_TOOLS_INSTALLED" deadline:NSProcessInfo.processInfo.systemUptime+600];
    if(error)dispatch_async(self.queue,^{[self.autoReverseSessions removeObject:ToolKey(session)];});
    completion(result,error);
   }];
  }];});
 });
}
- (void)analyzeBinaryFile:(NSURL *)file arguments:(NSDictionary *)args session:(NSString *)session completion:(void (^)(NSDictionary *,NSError *))completion{
 NSString *operation=args[@"operation"];NSSet *operations=[NSSet setWithArray:@[@"decompile",@"functions",@"cfg",@"xrefs",@"disassemble",@"strings",@"imports",@"sections",@"pcode"]];if(![operations containsObject:operation]){completion(nil,ISHError(@"العملية العكسية غير صالحة"));return;}
 uint64_t address=0;NSString *raw=args[@"address"];BOOL needs=[@[@"decompile",@"cfg",@"xrefs",@"disassemble",@"pcode"] containsObject:operation];if(needs){NSScanner *scan=[raw isKindOfClass:NSString.class]?[NSScanner scannerWithString:raw]:nil;if(!scan||![scan scanHexLongLong:&address]||!scan.isAtEnd||(address&3)){completion(nil,ISHError(@"الرجاء استخدام عنوان الوظيفة السداسية المحاذاة المؤكدة"));return;}}
 [self fileOperation:@"probe" path:@"/opt/dylix-reverse/usr/bin/radare2" arguments:@{} session:session completion:^(NSDictionary *probe,NSError *error){if(error||![probe[@"executable"] boolValue]){completion(nil,error?:ISHError(@"لم يتم تثبيت مجموعة الأدوات العكسية في هذه الجلسة؛ أول sandbox_reverse(operation=install)، واستخدم معالجة_القراءة للتأكد من أن رمز الخروج هو 0"));return;}
 [self importFile:file name:@"analysis-input.macho" session:session completion:^(NSDictionary *input,NSError *e){if(!input){completion(nil,e);return;}NSString *identifier=NSUUID.UUID.UUIDString,*dir=[@"/workspace/analysis/" stringByAppendingString:identifier],*output=[dir stringByAppendingPathComponent:[operation stringByAppendingPathExtension:[operation isEqual:@"decompile"]?@"c":[operation isEqual:@"pcode"]?@"txt":@"json"]],*addr=[NSString stringWithFormat:@"0x%llx",(unsigned long long)address];
 NSDictionary *commands=@{@"decompile":[NSString stringWithFormat:@"af @ %@;pdg @ %@",addr,addr],@"functions":@"aa;aflj",@"cfg":[NSString stringWithFormat:@"af @ %@;agfj @ %@",addr,addr],@"xrefs":[NSString stringWithFormat:@"aa;axtj @ %@",addr],@"disassemble":[NSString stringWithFormat:@"pdj 128 @ %@",addr],@"strings":@"izj",@"imports":@"iij",@"sections":@"iSj",@"pcode":[NSString stringWithFormat:@"s %@;pdgsd 32",addr]};
 NSString *(^quote)(NSString *)=^NSString *(NSString *s){return [@"'" stringByAppendingFormat:@"%@'",[s stringByReplacingOccurrencesOfString:@"'" withString:@"'\"'\"'"]];};
 NSString *command=[NSString stringWithFormat:@"mkdir -p %@ || exit 1; R2_PREFIX=/opt/dylix-reverse/usr R2_LIBR_PLUGINS=/opt/dylix-reverse/usr/lib/radare2/6.2.6 SLEIGHHOME=/opt/dylix-reverse/usr/lib/radare2/6.2.6/r2ghidra_sleigh timeout -s KILL 120 /opt/dylix-reverse/lib/ld-musl-aarch64.so.1 --library-path /opt/dylix-reverse/lib:/opt/dylix-reverse/usr/lib /opt/dylix-reverse/usr/bin/radare2 -N -q -e scr.color=0 -e scr.interactive=false -e bin.cache=true -e dir.plugins=/opt/dylix-reverse/usr/lib/radare2/6.2.6 -c %@ %@ > %@ 2> %@; rc=$?; printf 'DYLIX_ANALYSIS_EXIT=%%s\\n' \"$rc\"; head -c 1024 %@; exit \"$rc\"",quote(dir),quote([commands[operation] stringByAppendingString:@";q!"]),quote(input[@"path"]),quote(output),quote([dir stringByAppendingPathComponent:@"diagnostic.txt"]),quote([dir stringByAppendingPathComponent:@"diagnostic.txt"])];
 [self performProcess:@"start" arguments:@{@"command":command,@"timeout":@130} session:session completion:^(NSDictionary *r,NSError *e){if(!r){completion(nil,e);return;}NSMutableDictionary *result=[r mutableCopy];result[@"output_path"]=output;result[@"engine"]=@"radare2 6.2.6 + Ghidra native (r2ghidra)";result[@"operation"]=operation;result[@"input_sha256"]=input[@"sha256"]?:@"";result[@"note"]=@"لقد بدأت المهمة ولم يثبت نجاح التحليل. استخدم عملية القراءة لتأكيد رمز الخروج، ثم قم بقراءة ملفات sandbox_files لقراءة النتائج. التفكيك تقريبي للغة C، وليس كود المصدر الأصلي؛ فارغ/خالي/خطأ لا يمكن اعتبار JSON ناجحًا. مهلة التحليل هي 120 ثانية، والإدخال للقراءة فقط، وتبقى النتائج في هذه الجلسة Linux؛ يمكن تصديرها ومشاركتها.";completion(result,nil);}];
 }];}];
}

@end
