#import "../DocumentPresentation.h"
#import "TFIncoming.h"
#import "TFShareTransfer.h"
#import "TFShareGroups.h"
#import "../Terminal/Analysis/Binary/ZSTerminalBinary.h"
#import "../Terminal/Analysis/ClassDump/ZSTerminalClassDump.h"
#import "../../Vendor/MBProgressHUD/MBProgressHUD.h"

static UIViewController *Top(UIViewController *controller) {
    if (controller.presentedViewController) return Top(controller.presentedViewController);
    if ([controller isKindOfClass:UITabBarController.class]) return Top(((UITabBarController *)controller).selectedViewController);
    if ([controller isKindOfClass:UINavigationController.class]) return Top(((UINavigationController *)controller).topViewController);
    return controller;
}

static void IncomingAlert(UIViewController *host, NSString *title, NSString *message) {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleCancel handler:nil]];
    [host presentViewController:alert animated:YES completion:nil];
}

@interface ZSTerminalBinaryWorkbench : UITableViewController
@property NSDictionary *entry;
@property NSString *action;
@property NSString *query;
@property NSUInteger offset;
@property NSArray<NSString *> *rows;
@property NSDictionary *result;
@property BOOL busy;
@end

@implementation ZSTerminalBinaryWorkbench
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"تحليل Mach-O";
    self.action=@"overview";
    self.rows=@[];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]initWithImage:[UIImage systemImageNamed:@"line.3.horizontal.decrease.circle"] style:UIBarButtonItemStylePlain target:self action:@selector(showActions)];
    [self run];
}
- (void)showActions {
    NSArray *keys=@[@"overview",@"symbols",@"strings",@"disassemble",@"functions",@"headers"];
    NSArray *titles=@[@"معلومات الملف",@"الرموز",@"النصوص",@"تعليمات ARM64",@"الدوال",@"ترويسات Objective-C"];
    UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"نوع التحليل" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for(NSUInteger i=0;i<keys.count;i++){NSString *key=keys[i];[sheet addAction:[UIAlertAction actionWithTitle:titles[i] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *item){self.action=key;self.offset=0;[self run];}]];}
    [sheet addAction:[UIAlertAction actionWithTitle:@"بحث" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *item){UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"بحث في التحليل" message:nil preferredStyle:UIAlertControllerStyleAlert];[alert addTextFieldWithConfigurationHandler:^(UITextField *field){field.text=self.query;field.placeholder=@"نص أو رمز";}];[alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];[alert addAction:[UIAlertAction actionWithTitle:@"بحث" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){self.query=alert.textFields.firstObject.text;self.offset=0;[self run];}]];[self presentViewController:alert animated:YES completion:nil];}]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItem;
    [self presentViewController:sheet animated:YES completion:nil];
}
- (void)run {
    if(self.busy)return;self.busy=YES;
    NSDictionary *entry=self.entry;NSString *action=self.action,*query=self.query;NSUInteger offset=self.offset;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        NSError *error=nil;
        NSData *data=[NSData dataWithContentsOfFile:entry[@"path"] options:NSDataReadingMappedIfSafe error:&error];
        NSMutableDictionary *arguments=[@{@"action":action,@"offset":@(offset),@"limit":@200} mutableCopy];
        if(query.length)arguments[@"query"]=query;
        NSDictionary *result=data?ZSTerminalBinaryParse(data,arguments,&error):nil;
        dispatch_async(dispatch_get_main_queue(),^{
            self.busy=NO;self.result=result;
            NSMutableArray *rows=[NSMutableArray new];
            if(error)[rows addObject:error.localizedDescription];
            for(NSDictionary *item in [result[@"items"] isKindOfClass:NSArray.class]?result[@"items"]:@[]){
                NSString *row=item[@"instruction"]?[NSString stringWithFormat:@"%@  %@",item[@"address"]?:@"",item[@"instruction"]]:item[@"name"]?[NSString stringWithFormat:@"%@ · %@",item[@"name"],item[@"type"]?:@""]:item[@"text"]?:@"";
                [rows addObject:row];
            }
            if(result[@"cpu"])[rows insertObject:[NSString stringWithFormat:@"معمارية %@ · %@ بايت · %@",result[@"cpu"],result[@"bytes"],result[@"installName"]?:@"Mach-O"] atIndex:0];
            if([result[@"encrypted"] boolValue])[rows insertObject:@"الملف مشفر؛ قد يتعذر تحليل التعليمات." atIndex:0];
            if(!rows.count)[rows addObject:@"لا توجد نتائج لهذا البحث."];
            if([result[@"hasMore"] boolValue])[rows addObject:@"عرض المزيد"];
            self.rows=rows;[self.tableView reloadData];
        });
    });
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section{return self.rows.count;}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath{UITableViewCell *cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];cell.textLabel.text=self.rows[indexPath.row];cell.textLabel.numberOfLines=0;cell.textLabel.font=[UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];cell.textLabel.textColor=UIColor.labelColor;return cell;}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath{[tableView deselectRowAtIndexPath:indexPath animated:YES];if([self.rows[indexPath.row] isEqual:@"عرض المزيد"]){self.offset=[self.result[@"next_offset"] unsignedIntegerValue];[self run];}}
@end

@interface TFIncomingDetail : UITableViewController
@property NSDictionary *record;
@end
@implementation TFIncomingDetail
- (void)viewDidLoad{[super viewDidLoad];self.title=@"الملف الوارد";self.tableView.backgroundColor=UIColor.systemBackgroundColor;}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section{return 1+([[self.record[@"kind"] isEqual:@"binary"]]?1:0)+([self.record[@"kind"] isEqual:@"ipa"]?1:0);}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath{UITableViewCell *cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];if(!indexPath.row){cell.textLabel.text=self.record[@"name"];cell.detailTextLabel.text=[NSString stringWithFormat:@"%@ · %@",self.record[@"detail"],[NSByteCountFormatter stringFromByteCount:[self.record[@"bytes"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile]];cell.selectionStyle=UITableViewCellSelectionStyleNone;}else cell.textLabel.text=[[self.record[@"kind"] isEqual:@"binary"]]?@"تحليل الملف":"استخراج ترويسات IPA";return cell;}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if(!indexPath.row){NSURL *url=[NSURL fileURLWithPath:self.record[@"path"]];UIActivityViewController *share=[[UIActivityViewController alloc]initWithActivityItems:@[url] applicationActivities:nil];share.popoverPresentationController.sourceView=[tableView cellForRowAtIndexPath:indexPath];[self presentViewController:share animated:YES completion:nil];return;}
    if([[self.record[@"kind"] isEqual:@"binary"]]){ZSTerminalBinaryWorkbench *page=[ZSTerminalBinaryWorkbench new];page.entry=self.record;[self.navigationController pushViewController:page animated:YES];}
    else [self.navigationController pushViewController:ZSTerminalClassDumpController() animated:YES];
}
@end

@interface TFIncomingHistoryPage : UITableViewController
@property NSArray<NSDictionary *> *records;
@end
@implementation TFIncomingHistoryPage
- (void)viewDidLoad{[super viewDidLoad];self.title=@"الوثائق الواردة";self.records=@[];dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{NSString *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;NSMutableArray *items=[NSMutableArray new];for(NSString *base in @[[docs stringByAppendingPathComponent:@"الملف الاستلامي"],[docs stringByAppendingPathComponent:@"Incoming"]])for(NSString *identifier in [NSFileManager.defaultManager contentsOfDirectoryAtPath:base error:nil]){NSString *dir=[base stringByAppendingPathComponent:identifier];NSDictionary *r=[NSDictionary dictionaryWithContentsOfFile:[dir stringByAppendingPathComponent:@"receipt.plist"]];if(!r)r=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"receipt.json"]?:NSData.data] options:0 error:nil];if(![r isKindOfClass:NSDictionary.class]||![r[@"name"] isKindOfClass:NSString.class]||![r[@"kind"] isKindOfClass:NSString.class])continue;NSString *path=[dir stringByAppendingPathComponent:r[@"name"]];if(![NSFileManager.defaultManager fileExistsAtPath:path])continue;NSMutableDictionary *entry=[r mutableCopy];entry[@"path"]=path;[items addObject:entry];}dispatch_async(dispatch_get_main_queue(),^{self.records=items;[self.tableView reloadData];});});}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section{return self.records.count?:1;}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath{UITableViewCell *cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];if(!self.records.count){cell.textLabel.text=@"لا توجد ملفات واردة";return cell;}NSDictionary *record=self.records[indexPath.row];cell.textLabel.text=record[@"name"];cell.detailTextLabel.text=record[@"detail"];cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return cell;}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath{if(indexPath.row>=self.records.count)return;TFIncomingDetail *detail=[TFIncomingDetail new];detail.record=self.records[indexPath.row];[self.navigationController pushViewController:detail animated:YES];}
@end

void TFIncomingPresent(UIViewController *host,NSDictionary *record){UIViewController *top=Top(host);if(top.presentedViewController)return;TFIncomingDetail *page=[TFIncomingDetail new];page.record=record;UINavigationController *nav=[[UINavigationController alloc]initWithRootViewController:page];nav.modalPresentationStyle=UIModalPresentationPageSheet;[top presentViewController:nav animated:YES completion:nil];}
static NSMutableArray<NSURL *> *Queue;static BOOL Staging;static NSURL *ActiveURL;
static void Process(UIViewController *host){if(Staging||!Queue.count)return;UIViewController *top=Top(host);if(top.presentedViewController)return;NSURL *url=Queue.firstObject;[Queue removeObjectAtIndex:0];Staging=YES;ActiveURL=url;MBProgressHUD *hud=[MBProgressHUD showHUDAddedTo:top.view animated:YES];hud.label.text=@"جارٍ استلام الملف";dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{NSError *error=nil;NSDictionary *record=TFIncomingStage(url,&error);dispatch_async(dispatch_get_main_queue(),^{Staging=NO;ActiveURL=nil;[hud hideAnimated:YES];if(record)TFIncomingPresent(host,record);else IncomingAlert(top,@"تعذر استلام الملف",error.localizedDescription?:@"تعذر قراءة الملف.");});});}
void TFIncomingReceive(UIViewController *host,NSURL *url){if(!url.isFileURL||[ActiveURL isEqual:url])return;if(!Queue)Queue=[NSMutableArray new];if(Queue.count<20&&![Queue containsObject:url])[Queue addObject:url];Process(host);}
void TFIncomingDrain(UIViewController *host){if(!host||Staging)return;NSString *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;for(NSURL *url in TFShareTransferPending(docs)){if(!Queue)Queue=[NSMutableArray new];if(Queue.count<20&&![Queue containsObject:url])[Queue addObject:url];}Process(host);}
UIViewController *TFIncomingHistory(void){return [TFIncomingHistoryPage new];}
