#import "GitPATGuide.h"
UIViewController *TMCGitPATGuideController(void){
 UIViewController *page=[UIViewController new];page.title=@"إعداد GitHub";page.view.backgroundColor=UIColor.systemBackgroundColor;
 UILabel *label=[UILabel new];label.translatesAutoresizingMaskIntoConstraints=NO;label.numberOfLines=0;label.textAlignment=NSTextAlignmentNatural;label.textColor=UIColor.secondaryLabelColor;label.text=@"أنشئ رمز وصول شخصياً بصلاحية المستودعات، ثم أدخله في إعداد الحساب.";[page.view addSubview:label];
 [NSLayoutConstraint activateConstraints:@[[label.leadingAnchor constraintEqualToAnchor:page.view.layoutMarginsGuide.leadingAnchor],[label.trailingAnchor constraintEqualToAnchor:page.view.layoutMarginsGuide.trailingAnchor],[label.centerYAnchor constraintEqualToAnchor:page.view.centerYAnchor]]];return page;
}
