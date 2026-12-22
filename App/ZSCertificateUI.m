#import "ZSCertificateUI.h"
#import "ZSCertificate.h"
#import "StudioLanguage.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface ZSCertificateSettings : UITableViewController <UIDocumentPickerDelegate>
@property (nonatomic, strong) NSURL *pickedP12;
@property (nonatomic, strong) NSURL *pickedProvision;
@property (nonatomic, strong) UITextField *passwordField;
@property (nonatomic) NSInteger picking; // 0 = p12, 1 = provision
@end

@implementation ZSCertificateSettings

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"الشهادة";
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 52;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return ZSCertificateStore.sharedStore.hasCertificate ? 4 : 1;
    if (section == 1) return 4; // p12, provision, password, import
    return ZSCertificateStore.sharedStore.hasCertificate ? 1 : 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return ZSStudioLocalized(@[@"الشهادة الحالية", @"استيراد الشهادة", @""][section]);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section != 1) return nil;
    return ZSStudioLocalized(@"يُنسخ الملفان داخل الستوديو فقط، ولا يُعدَّل الأصل ولا يُرسل لأي جهة. التوقيع يتم محلياً على الجهاز.");
}

- (UITableViewCell *)cellWithTitle:(NSString *)title detail:(NSString *)detail
                              icon:(NSString *)icon disclosure:(BOOL)disclosure {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                   reuseIdentifier:nil];
    cell.textLabel.text = title;
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.text = detail;
    cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (icon) cell.imageView.image = [UIImage systemImageNamed:icon];
    cell.accessoryType = disclosure ? UITableViewCellAccessoryDisclosureIndicator
                                    : UITableViewCellAccessoryNone;
    cell.selectionStyle = disclosure ? UITableViewCellSelectionStyleDefault
                                     : UITableViewCellSelectionStyleNone;
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    ZSCertificateStore *store = ZSCertificateStore.sharedStore;
    if (indexPath.section == 0) {
        if (!store.hasCertificate)
            return [self cellWithTitle:@"لا توجد شهادة مستوردة" detail:nil
                                  icon:@"person.crop.circle.badge.xmark" disclosure:NO];
        NSDateFormatter *formatter = [NSDateFormatter new];
        formatter.dateStyle = NSDateFormatterMediumStyle;
        formatter.locale = [NSLocale localeWithLocaleIdentifier:
            ZSStudioLanguageIsEnglish() ? @"en" : @"ar"];
        NSString *expiry = store.expirationDate ? [formatter stringFromDate:store.expirationDate] : @"—";
        if (store.isExpired) expiry = [expiry stringByAppendingString:@" — منتهية"];
        switch (indexPath.row) {
            case 0: return [self cellWithTitle:@"الشهادة" detail:store.certificateName ?: @"—"
                                          icon:@"person.crop.circle.badge.checkmark" disclosure:NO];
            case 1: return [self cellWithTitle:@"الفريق" detail:store.teamIdentifier ?: @"—"
                                          icon:@"person.2" disclosure:NO];
            case 2: return [self cellWithTitle:@"ملف التوفير" detail:store.provisionName ?: @"—"
                                          icon:@"doc.badge.gearshape" disclosure:NO];
            default: return [self cellWithTitle:@"تاريخ الانتهاء" detail:expiry
                                           icon:@"calendar" disclosure:NO];
        }
    }
    if (indexPath.section == 1) {
        switch (indexPath.row) {
            case 0: return [self cellWithTitle:@"ملف الشهادة (.p12)"
                                        detail:self.pickedP12.lastPathComponent ?: @"اختيار ملف"
                                          icon:@"doc" disclosure:YES];
            case 1: return [self cellWithTitle:@"ملف التوفير (.mobileprovision)"
                                        detail:self.pickedProvision.lastPathComponent ?: @"اختيار ملف"
                                          icon:@"doc" disclosure:YES];
            case 2: {
                UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                                               reuseIdentifier:nil];
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
                if (!self.passwordField) {
                    self.passwordField = [UITextField new];
                    self.passwordField.placeholder = @"كلمة المرور (اختيارية)";
                    self.passwordField.secureTextEntry = YES;
                    self.passwordField.autocorrectionType = UITextAutocorrectionTypeNo;
                    self.passwordField.autocapitalizationType = UITextAutocapitalizationTypeNone;
                    self.passwordField.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
                    self.passwordField.textAlignment = NSTextAlignmentLeft;
                }
                self.passwordField.frame = CGRectInset(cell.contentView.bounds, 16, 6);
                self.passwordField.autoresizingMask =
                    UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [cell.contentView addSubview:self.passwordField];
                return cell;
            }
            default: {
                UITableViewCell *cell = [self cellWithTitle:@"استيراد الشهادة" detail:nil
                                                       icon:@"square.and.arrow.down" disclosure:NO];
                cell.textLabel.textAlignment = NSTextAlignmentCenter;
                cell.selectionStyle = UITableViewCellSelectionStyleDefault;
                BOOL ready = self.pickedP12 && self.pickedProvision;
                cell.textLabel.textColor = ready ? UIColor.labelColor : UIColor.tertiaryLabelColor;
                return cell;
            }
        }
    }
    UITableViewCell *cell = [self cellWithTitle:@"حذف الشهادة المستوردة" detail:nil
                                           icon:@"trash" disclosure:NO];
    cell.textLabel.textColor = UIColor.systemRedColor;
    cell.textLabel.textAlignment = NSTextAlignmentCenter;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1 && indexPath.row < 2) {
        self.picking = indexPath.row;
        // asCopy: the picker hands us a copy; the original is untouched.
        UIDocumentPickerViewController *picker =
            [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
        picker.delegate = self;
        picker.allowsMultipleSelection = NO;
        [self presentViewController:picker animated:YES completion:nil];
        return;
    }
    if (indexPath.section == 1 && indexPath.row == 3) {
        [self confirmImport];
        return;
    }
    if (indexPath.section == 2) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"حذف الشهادة المستوردة"
                             message:@"سيُحذف فقط نسخ الستوديو من الملفين وكلمة المرور المحفوظة. ملفاتك الأصلية وشهادتك لا تتأثر."
                      preferredStyle:UIAlertControllerStyleAlert];
        __weak typeof(self) weakSelf = self;
        [alert addAction:[UIAlertAction actionWithTitle:@"حذف" style:UIAlertActionStyleDestructive
                                                handler:^(__unused UIAlertAction *action) {
            [ZSCertificateStore.sharedStore deleteCertificate];
            weakSelf.pickedP12 = nil;
            weakSelf.pickedProvision = nil;
            weakSelf.passwordField.text = @"";
            [weakSelf.tableView reloadData];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

- (void)confirmImport {
    if (!self.pickedP12 || !self.pickedProvision) {
        [self showMessage:@"اختر ملف الشهادة وملف التوفير أولاً."];
        return;
    }
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"استيراد الشهادة"
                         message:@"يُنسخ الملفان داخل الستوديو فقط، ولا يُعدَّل الأصل ولا يُرسل لأي جهة. التوقيع يتم محلياً على الجهاز، وكلمة المرور إن وُجدت تُحفظ في سلسلة المفاتيح."
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"استيراد" style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        NSError *error = nil;
        BOOL ok = [ZSCertificateStore.sharedStore importP12AtURL:weakSelf.pickedP12
                                                  provisionAtURL:weakSelf.pickedProvision
                                                        password:weakSelf.passwordField.text ?: @""
                                                           error:&error];
        if (!ok) {
            [weakSelf showMessage:error.localizedDescription ?: @"تعذر استيراد الشهادة."];
            return;
        }
        weakSelf.pickedP12 = nil;
        weakSelf.pickedProvision = nil;
        weakSelf.passwordField.text = @"";
        [weakSelf.tableView reloadData];
        [weakSelf showMessage:@"تم استيراد الشهادة. المعاينة والتوقيع يعملان الآن بضغطة واحدة دون إعادة إدخال."];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showMessage:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"الشهادة"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    NSString *ext = url.pathExtension.lowercaseString;
    if (self.picking == 0) {
        if (![ext isEqual:@"p12"]) { [self showMessage:@"اختر ملف شهادة بصيغة .p12."]; return; }
        self.pickedP12 = url;
    } else {
        if (![ext isEqual:@"mobileprovision"]) {
            [self showMessage:@"اختر ملف توفير بصيغة .mobileprovision."];
            return;
        }
        self.pickedProvision = url;
    }
    [self.tableView reloadData];
}

@end

UIViewController *ZSCertificateSettingsController(void) {
    return [[ZSCertificateSettings alloc] initWithStyle:UITableViewStyleInsetGrouped];
}
