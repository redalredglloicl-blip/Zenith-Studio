#import "ZTViewController.h"

@implementation ZTViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UILabel *label = [[UILabel alloc] init];
    label.text = @"ZenithTest يعمل";
    label.font = [UIFont systemFontOfSize:28 weight:UIFontWeightBold];
    label.textAlignment = NSTextAlignmentCenter;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:label];

    [NSLayoutConstraint activateConstraints:@[
        [label.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [label.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor
                                            constant:24],
        [label.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor
                                             constant:-24],
    ]];
}

@end
