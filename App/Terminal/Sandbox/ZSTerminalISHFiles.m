#import "ZSTerminalISHFiles.h"
#import "ZSTerminalISHRuntime.h"
#import "ZSTerminalISHExports.h"
#import "../TerminalUIHelpers.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface ZSTerminalLinuxTextEditor : UIViewController
@property NSString *terminalID;
@property NSString *path;
@property NSDictionary *file;
@property UITextView *text;
@end

@implementation ZSTerminalLinuxTextEditor
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.path.lastPathComponent;
    self.view.backgroundColor = UIColor.blackColor;
    self.text = [[UITextView alloc] initWithFrame:self.view.bounds];
    self.text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.text.backgroundColor = UIColor.blackColor;
    self.text.textColor = UIColor.whiteColor;
    self.text.font = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];
    self.text.text = self.file[@"content"];
    self.text.textContainerInset = UIEdgeInsetsMake(16, 12, 16, 12);
    [self.view addSubview:self.text];
    self.navigationItem.rightBarButtonItem = ZSTerminalBar(@"checkmark", @"حفظ", self, @selector(save));
}
- (void)save {
    self.navigationItem.rightBarButtonItem.enabled = NO;
    [ZSTerminalISHRuntime.shared fileOperation:@"write"
                                           path:self.path
                                     arguments:@{@"content": self.text.text, @"sha256": self.file[@"sha256"] ?: @""}
                                        session:self.terminalID
                                     completion:^(NSDictionary *result, NSError *error) {
        self.navigationItem.rightBarButtonItem.enabled = YES;
        if (error) {
            ZSTerminalAlert(self, @"تعذر الحفظ", error.localizedDescription);
        } else {
            self.file = result;
            ZSTerminalAlert(self, @"تم الحفظ", @"حُفظ الملف في بيئة الطرفية.");
        }
    }];
}
@end

@interface ZSTerminalLinuxFiles : UITableViewController <UIDocumentPickerDelegate>
@property NSString *terminalID;
@property NSString *path;
@property NSArray<NSDictionary *> *items;
@property NSString *status;
@property BOOL busy;
@end

@implementation ZSTerminalLinuxFiles
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [self.path isEqual:@"/"] ? @"ملفات Linux" : self.path.lastPathComponent;
    self.view.backgroundColor = UIColor.blackColor;
    self.tableView.backgroundColor = UIColor.blackColor;
    self.navigationItem.leftItemsSupplementBackButton = YES;
    self.navigationItem.leftBarButtonItem = ZSTerminalBar(@"arrow.up", @"المجلد الأعلى", self, @selector(parent));
    self.navigationItem.rightBarButtonItems = @[
        ZSTerminalBar(@"arrow.clockwise", @"تحديث", self, @selector(reload)),
        ZSTerminalBar(@"plus", @"إضافة", self, @selector(add))
    ];
    [self reload];
}
- (void)parent {
    if (self.busy || [self.path isEqual:@"/"]) return;
    self.path = self.path.stringByDeletingLastPathComponent;
    if (!self.path.length) self.path = @"/";
    self.title = [self.path isEqual:@"/"] ? @"ملفات Linux" : self.path.lastPathComponent;
    [self reload];
}
- (void)reload {
    if (self.busy) return;
    self.busy = YES;
    self.status = @"جارٍ تحميل الملفات…";
    [self.tableView reloadData];
    [ZSTerminalISHRuntime.shared fileOperation:@"list" path:self.path arguments:@{} session:self.terminalID completion:^(NSDictionary *result, NSError *error) {
        self.busy = NO;
        self.items = [result[@"items"] isKindOfClass:NSArray.class] ? result[@"items"] : @[];
        self.status = error.localizedDescription ?: [NSString stringWithFormat:@"%lu عناصر", (unsigned long)self.items.count];
        [self.tableView reloadData];
    }];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.items.count;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.status.length ? self.status : @"لا توجد ملفات";
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *item = self.items[indexPath.row];
    BOOL directory = [item[@"kind"] isEqual:@"directory"];
    NSString *detail = directory ? @"مجلد" : [NSByteCountFormatter stringFromByteCount:[item[@"bytes"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile];
    UITableViewCell *cell = ZSTerminalCell(item[@"name"] ?: @"", detail, directory ? @"folder" : @"doc");
    cell.accessoryType = directory ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *item = self.items[indexPath.row];
    if ([item[@"kind"] isEqual:@"directory"]) {
        ZSTerminalLinuxFiles *page = [[ZSTerminalLinuxFiles alloc] initWithStyle:UITableViewStyleInsetGrouped];
        page.terminalID = self.terminalID;
        page.path = item[@"path"];
        [self.navigationController pushViewController:page animated:YES];
        return;
    }
    if (![item[@"kind"] isEqual:@"file"]) return;
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:item[@"name"] message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"فتح ملف نصي" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [ZSTerminalISHRuntime.shared fileOperation:@"read" path:item[@"path"] arguments:@{} session:self.terminalID completion:^(NSDictionary *file, NSError *error) {
            if (error) {
                ZSTerminalAlert(self, @"تعذر فتح الملف", error.localizedDescription);
                return;
            }
            ZSTerminalLinuxTextEditor *editor = [ZSTerminalLinuxTextEditor new];
            editor.terminalID = self.terminalID;
            editor.path = item[@"path"];
            editor.file = file;
            [self.navigationController pushViewController:editor animated:YES];
        }];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"تصدير ومشاركة" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [ZSTerminalISHRuntime.shared exportFile:item[@"path"] session:self.terminalID completion:^(NSDictionary *output, NSError *error) {
            NSURL *url = output ? ZSTerminalISHExportURL(output, self.terminalID) : nil;
            if (!url) {
                ZSTerminalAlert(self, @"تعذر التصدير", error.localizedDescription ?: @"تعذر إنشاء نسخة آمنة من الملف.");
                return;
            }
            UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
            share.popoverPresentationController.sourceView = [tableView cellForRowAtIndexPath:indexPath];
            share.popoverPresentationController.sourceRect = [tableView cellForRowAtIndexPath:indexPath].bounds;
            [self presentViewController:share animated:YES completion:nil];
        }];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView = [tableView cellForRowAtIndexPath:indexPath];
    menu.popoverPresentationController.sourceRect = [tableView cellForRowAtIndexPath:indexPath].bounds;
    [self presentViewController:menu animated:YES completion:nil];
}
- (void)add {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"إضافة ملف" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *kind in @[@"مجلد", @"ملف نصي"]) {
        [menu addAction:[UIAlertAction actionWithTitle:[@"إنشاء " stringByAppendingString:kind] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            UIAlertController *prompt = [UIAlertController alertControllerWithTitle:action.title message:nil preferredStyle:UIAlertControllerStyleAlert];
            [prompt addTextFieldWithConfigurationHandler:nil];
            [prompt addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
            [prompt addAction:[UIAlertAction actionWithTitle:@"إنشاء" style:UIAlertActionStyleDefault handler:^(UIAlertAction *confirm) {
                NSString *name = prompt.textFields.firstObject.text;
                if (!name.length || ![name isEqual:name.lastPathComponent] || [name isEqual:@"."] || [name isEqual:@".."]) {
                    ZSTerminalAlert(self, @"اسم غير صالح", @"أدخل اسماً واحداً صالحاً للملف أو المجلد.");
                    return;
                }
                BOOL directory = [kind isEqual:@"مجلد"];
                [ZSTerminalISHRuntime.shared fileOperation:directory ? @"mkdir" : @"write"
                                                       path:[self.path stringByAppendingPathComponent:name]
                                                 arguments:directory ? @{} : @{@"content": @"", @"sha256": @"missing"}
                                                    session:self.terminalID
                                                 completion:^(NSDictionary *result, NSError *error) {
                    if (error) ZSTerminalAlert(self, @"تعذر الإنشاء", error.localizedDescription);
                    else [self reload];
                }];
            }]];
            [self presentViewController:prompt animated:YES completion:nil];
        }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"استيراد نسخة" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItems.lastObject;
    [self presentViewController:menu animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    for (NSURL *url in urls) {
        [ZSTerminalISHRuntime.shared importFile:url name:url.lastPathComponent session:self.terminalID completion:^(NSDictionary *result, NSError *error) {
            if (error) ZSTerminalAlert(self, @"تعذر الاستيراد", error.localizedDescription);
            else [self reload];
        }];
    }
}
@end

UIViewController *ZSTerminalISHFilesController(NSString *session, NSString *projectRoot) {
    ZSTerminalLinuxFiles *page = [[ZSTerminalLinuxFiles alloc] initWithStyle:UITableViewStyleInsetGrouped];
    page.terminalID = session;
    page.path = @"/workspace";
    return page;
}
