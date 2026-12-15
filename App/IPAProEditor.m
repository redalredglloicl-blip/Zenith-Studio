#import "IPAProEditor.h"

@interface IPAProTextView : UITextView
@property(nonatomic,copy)void (^searchReplaceHandler)(void);
@property(nonatomic,copy)void (^deleteAllHandler)(void);
@end
@implementation IPAProTextView
-(void)copyAllText:(id)sender{if(self.text.length)UIPasteboard.generalPasteboard.string=self.text;}
-(void)deleteAllText:(id)sender{if(self.deleteAllHandler)self.deleteAllHandler();}
-(void)searchReplaceText:(id)sender{if(self.searchReplaceHandler)self.searchReplaceHandler();}
-(BOOL)canPerformAction:(SEL)action withSender:(id)sender{
 if(action==@selector(copyAllText:))return self.text.length>0;
 if(action==@selector(deleteAllText:))return self.editable&&self.text.length>0;
 if(action==@selector(searchReplaceText:))return self.searchReplaceHandler!=nil;
 return [super canPerformAction:action withSender:sender];
}
@end
@interface IPAProEditorViewController () <UITextViewDelegate,UITextFieldDelegate>
@property(nonatomic)UITextView *editor;
@property(nonatomic)UITextView *gutter;
@property(nonatomic)UIScrollView *toolbar;
@property(nonatomic)UIView *searchBar;
@property(nonatomic)UITextField *searchField;
@property(nonatomic)UITextField *replaceField;
@property(nonatomic)UILabel *countLabel;
@property(nonatomic)UILabel *statusLabel;
@property(nonatomic,readwrite)BOOL dirty;
@property(nonatomic)BOOL wrap;
@property(nonatomic)BOOL searchVisible;
@property(nonatomic)CGFloat fontSize;
@property(nonatomic)NSMutableArray *undoStack;
@property(nonatomic)NSMutableArray *redoStack;
@property(nonatomic)NSDate *lastSnapshot;
@property(nonatomic)NSArray *matches;
@property(nonatomic)NSInteger matchIndex;
-(void)notifyTextChanged;
@end
@implementation IPAProEditorViewController
// Every mutation must funnel through here. When embedded, the parent
// (StudioEditor) owns autosave/draft and only learns about edits via
// onTextChanged; toolbar/symbol/undo edits that skipped this looked
// applied on screen but were never saved, so they vanished on return.
-(void)notifyTextChanged{if(self.onTextChanged)self.onTextChanged();}
-(instancetype)initWithFilePath:(NSString *)filePath projectPath:(NSString *)projectPath{if((self=[super init])){_filePath=[filePath copy];_projectPath=[projectPath copy];_undoStack=[NSMutableArray array];_redoStack=[NSMutableArray array];_matches=@[];_matchIndex=-1;_wrap=YES;_fontSize=[NSUserDefaults.standardUserDefaults floatForKey:@"IPAEditorFontSize"];if(_fontSize<10||_fontSize>28)_fontSize=14;}return self;}
-(void)viewDidLoad{[super viewDidLoad];self.title=self.filePath.lastPathComponent;self.view.backgroundColor=[UIColor colorWithWhite:0.07 alpha:1];self.view.semanticContentAttribute=UISemanticContentAttributeForceRightToLeft;
 self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"حفظ" style:UIBarButtonItemStyleDone target:self action:@selector(saveFile)];
 self.toolbar=[UIScrollView new];self.toolbar.showsHorizontalScrollIndicator=NO;self.toolbar.delaysContentTouches=NO;self.toolbar.canCancelContentTouches=YES;self.toolbar.backgroundColor=[UIColor colorWithWhite:0.13 alpha:1];[self.view addSubview:self.toolbar];
 NSArray *titles=@[@"بحث",@"الكل",@"نسخ",@"قص",@"لصق",@"حذف",@"تراجع",@"إعادة",@"سطر",@"تعليق",@"تكرار سطر",@"حذف سطر",@"نقل لأعلى",@"نقل لأسفل",@"إزاحة",@"إلغاء إزاحة",@"مقتطفات",@"بحث المشروع",@"خط +",@"خط −",@"التفاف",@"إعادة تسمية",@"مشاركة",@"نسخ الكل",@"حذف الكل"];
 CGFloat x=8;for(NSUInteger i=0;i<titles.count;i++){UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];b.tag=i+1;[b setTitle:titles[i] forState:UIControlStateNormal];b.titleLabel.font=[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];b.tintColor=UIColor.secondaryLabelColor;b.backgroundColor=[UIColor colorWithWhite:0.2 alpha:1];b.layer.cornerRadius=8;[b sizeToFit];CGRect f=b.frame;f.origin=CGPointMake(x,6);f.size.width+=18;f.size.height=34;b.frame=f;x+=f.size.width+8;[b addTarget:self action:@selector(toolTapped:) forControlEvents:UIControlEventTouchUpInside];[self.toolbar addSubview:b];}
 self.toolbar.contentSize=CGSizeMake(x,46);
 self.searchBar=[UIView new];self.searchBar.backgroundColor=[UIColor colorWithWhite:0.13 alpha:1];self.searchBar.hidden=YES;[self.view addSubview:self.searchBar];
 self.searchField=[self makeField:@"بحث"];self.replaceField=[self makeField:@"استبدال بـ"];
 [self.searchBar addSubview:self.searchField];[self.searchBar addSubview:self.replaceField];
 self.countLabel=[UILabel new];self.countLabel.textColor=UIColor.whiteColor;self.countLabel.font=[UIFont systemFontOfSize:13];self.countLabel.textAlignment=NSTextAlignmentCenter;[self.searchBar addSubview:self.countLabel];
 NSArray *searchTitles=@[@"السابق",@"التالي",@"استبدال",@"الكل"];
 for(NSUInteger i=0;i<searchTitles.count;i++){UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];b.tag=101+i;[b setTitle:searchTitles[i] forState:UIControlStateNormal];b.tintColor=UIColor.secondaryLabelColor;[b addTarget:self action:@selector(searchTapped:) forControlEvents:UIControlEventTouchUpInside];[self.searchBar addSubview:b];}
 self.gutter=[UITextView new];self.gutter.editable=NO;self.gutter.selectable=NO;self.gutter.scrollEnabled=YES;self.gutter.backgroundColor=[UIColor colorWithWhite:0.1 alpha:1];self.gutter.textColor=UIColor.grayColor;self.gutter.textAlignment=NSTextAlignmentRight;self.gutter.semanticContentAttribute=UISemanticContentAttributeForceLeftToRight;[self.view addSubview:self.gutter];
 self.editor=[IPAProTextView new];self.editor.delegate=self;__weak typeof(self) weakSelf=self;((IPAProTextView *)self.editor).searchReplaceHandler=^{[weakSelf showSearch];};((IPAProTextView *)self.editor).deleteAllHandler=^{[weakSelf confirmDeleteAll];};self.editor.backgroundColor=[UIColor colorWithWhite:0.07 alpha:1];self.editor.textColor=UIColor.whiteColor;self.editor.tintColor=UIColor.secondaryLabelColor;self.editor.semanticContentAttribute=UISemanticContentAttributeForceLeftToRight;self.editor.autocorrectionType=UITextAutocorrectionTypeNo;self.editor.autocapitalizationType=UITextAutocapitalizationTypeNone;self.editor.smartQuotesType=UITextSmartQuotesTypeNo;self.editor.smartDashesType=UITextSmartDashesTypeNo;self.editor.keyboardDismissMode=UIScrollViewKeyboardDismissModeInteractive;self.editor.alwaysBounceVertical=YES;[self.view addSubview:self.editor];
 self.statusLabel=[UILabel new];self.statusLabel.backgroundColor=[UIColor colorWithWhite:0.13 alpha:1];self.statusLabel.textColor=UIColor.whiteColor;self.statusLabel.font=[UIFont systemFontOfSize:13];self.statusLabel.textAlignment=NSTextAlignmentCenter;[self.view addSubview:self.statusLabel];
 [self installSymbolBar];[self applyFont];
 NSError *error=nil;NSString *text=[NSString stringWithContentsOfFile:self.filePath encoding:NSUTF8StringEncoding error:&error];
 if(!text)text=[NSString stringWithContentsOfFile:self.filePath encoding:NSISOLatin1StringEncoding error:nil]?:@"";
 self.editor.text=text;self.dirty=NO;[self refreshAll];
}
-(UITextField *)makeField:(NSString *)placeholder{UITextField *f=[UITextField new];f.placeholder=placeholder;f.textColor=UIColor.whiteColor;f.backgroundColor=[UIColor colorWithWhite:0.2 alpha:1];f.layer.cornerRadius=8;f.delegate=self;f.autocorrectionType=UITextAutocorrectionTypeNo;f.autocapitalizationType=UITextAutocapitalizationTypeNone;f.returnKeyType=UIReturnKeySearch;[f addTarget:self action:@selector(searchChanged) forControlEvents:UIControlEventEditingChanged];return f;}
-(void)viewDidLayoutSubviews{[super viewDidLayoutSubviews];CGRect safe=self.view.safeAreaLayoutGuide.layoutFrame;CGFloat w=self.view.bounds.size.width;CGFloat layoutTop=self.embedded?0:safe.origin.y;CGFloat layoutBottom=self.embedded?self.view.bounds.size.height:safe.origin.y+safe.size.height;
 self.toolbar.frame=CGRectMake(0,layoutTop,w,46);
 CGFloat searchHeight=self.searchVisible?92:0;self.searchBar.frame=CGRectMake(0,layoutTop+46,w,searchHeight);
 if(self.searchVisible){self.searchField.frame=CGRectMake(8,6,w-16,38);self.replaceField.frame=CGRectMake(8,50,w*0.52,38);self.countLabel.frame=CGRectMake(w*0.52+12,50,58,38);
  CGFloat bx=w*0.52+74;for(UIView *v in self.searchBar.subviews)if([v isKindOfClass:UIButton.class]){v.frame=CGRectMake(bx,50,52,38);bx+=54;}}
 CGFloat top=layoutTop+46+searchHeight;CGFloat bottom=layoutBottom-30;
 self.gutter.frame=CGRectMake(0,top,46,bottom-top);self.editor.frame=CGRectMake(46,top,w-46,bottom-top);
 self.statusLabel.frame=CGRectMake(0,bottom,w,30);}
-(void)viewWillDisappear:(BOOL)animated{[super viewWillDisappear:animated];if(!self.dirty)return;if(self.embedded)[self notifyTextChanged];else[self saveFile];}
-(void)installSymbolBar{UILabel *hint=nil;(void)hint;UIScrollView *bar=[[UIScrollView alloc] initWithFrame:CGRectMake(0,0,self.view.bounds.size.width,44)];bar.backgroundColor=[UIColor colorWithWhite:0.16 alpha:1];bar.showsHorizontalScrollIndicator=NO;bar.delaysContentTouches=NO;bar.canCancelContentTouches=YES;
 NSArray *symbols=@[@"{",@"}",@"[",@"]",@"(",@")",@"@",@"\"",@"'",@";",@":",@"=",@"<",@">",@"/",@"*",@"+",@"-",@"_",@".",@",",@"#",@"$",@"%",@"&",@"|",@"!",@"?",@"\\"];
 CGFloat x=6;for(NSString *s in symbols){UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];[b setTitle:s forState:UIControlStateNormal];b.titleLabel.font=[UIFont monospacedSystemFontOfSize:17 weight:UIFontWeightMedium];b.tintColor=UIColor.whiteColor;b.backgroundColor=[UIColor colorWithWhite:0.25 alpha:1];b.layer.cornerRadius=7;b.frame=CGRectMake(x,5,38,34);x+=44;[b addTarget:self action:@selector(symbolTapped:) forControlEvents:UIControlEventTouchUpInside];[bar addSubview:b];}
 UIButton *hide=[UIButton buttonWithType:UIButtonTypeSystem];[hide setTitle:@"إخفاء" forState:UIControlStateNormal];hide.tintColor=UIColor.secondaryLabelColor;hide.frame=CGRectMake(x,5,62,34);[hide addTarget:self action:@selector(hideKeyboard) forControlEvents:UIControlEventTouchUpInside];[bar addSubview:hide];x+=68;
 bar.contentSize=CGSizeMake(x,44);self.editor.inputAccessoryView=bar;}
-(void)hideKeyboard{[self.view endEditing:YES];}
-(void)symbolTapped:(UIButton *)sender{if(!sender.currentTitle.length)return;[self insertText:sender.currentTitle];[self.editor becomeFirstResponder];}
-(void)applyFont{UIFont *font=[UIFont monospacedSystemFontOfSize:self.fontSize weight:UIFontWeightRegular];self.editor.font=font;self.gutter.font=font;[NSUserDefaults.standardUserDefaults setFloat:self.fontSize forKey:@"IPAEditorFontSize"];}
-(void)refreshAll{[self highlight];[self updateGutter];[self updateStatus];}
-(void)updateGutter{NSUInteger lines=[self.editor.text componentsSeparatedByString:@"\n"].count;NSMutableString *numbers=[NSMutableString string];for(NSUInteger i=1;i<=lines;i++)[numbers appendFormat:@"%lu\n",(unsigned long)i];self.gutter.text=numbers;self.gutter.font=self.editor.font;self.gutter.contentOffset=CGPointMake(0,self.editor.contentOffset.y);}
-(void)updateStatus{NSRange sel=self.editor.selectedRange;NSString *before=sel.location<=self.editor.text.length?[self.editor.text substringToIndex:sel.location]:@"";NSArray *parts=[before componentsSeparatedByString:@"\n"];NSUInteger line=parts.count;NSUInteger column=[parts.lastObject length]+1;
 self.statusLabel.text=[NSString stringWithFormat:@"السطر %lu، العمود %lu • %@",(unsigned long)line,(unsigned long)column,self.dirty?@"غير محفوظ":@"محفوظ"];
 if(!self.embedded)self.title=[NSString stringWithFormat:@"%@%@",self.filePath.lastPathComponent,self.dirty?@" •":@""];}
-(void)highlight{NSString *text=self.editor.text?:@"";if(text.length>250000)return;NSRange sel=self.editor.selectedRange;CGPoint offset=self.editor.contentOffset;
 NSMutableAttributedString *attr=[[NSMutableAttributedString alloc] initWithString:text attributes:@{NSFontAttributeName:self.editor.font?:[UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular],NSForegroundColorAttributeName:UIColor.whiteColor}];
 NSString *language=self.filePath.pathExtension.lowercaseString;
 NSArray *rules=nil;
 if([@[@"swift"] containsObject:language])rules=@[
  @[@"\\b(import|let|var|func|class|struct|enum|protocol|extension|if|else|for|in|while|switch|case|guard|return|throw|try|catch|defer|self|Self|static|final|public|private|internal|async|await|true|false|nil)\\b",UIColor.secondaryLabelColor],
  @[@"\\b(String|Int|Double|Float|Bool|Void|Array|Dictionary|Set|Any|Character|Optional|Zenith)\\b",UIColor.secondaryLabelColor],
  @[@"\\b[0-9]+(\\.[0-9]+)?\\b",UIColor.secondaryLabelColor],
  @[@"\"([^\"\\\\]|\\\\.)*\"|'([^'\\\\]|\\\\.)*'",UIColor.secondaryLabelColor],
  @[@"//.*|/\\*[\\s\\S]*?\\*/",UIColor.systemGrayColor]];
 else if([@[@"dart"] containsObject:language])rules=@[
  @[@"\\b(import|export|part|class|extends|implements|with|abstract|static|final|const|var|late|void|if|else|for|in|while|switch|case|break|continue|return|throw|try|catch|async|await|true|false|null|this|new|Zenith)\\b",UIColor.secondaryLabelColor],
  @[@"\\b(String|int|double|num|bool|dynamic|Object|List|Map|Set|Future|Widget)\\b",UIColor.secondaryLabelColor],
  @[@"\\b[0-9]+(\\.[0-9]+)?\\b",UIColor.secondaryLabelColor],
  @[@"\"([^\"\\\\]|\\\\.)*\"|'([^'\\\\]|\\\\.)*'",UIColor.secondaryLabelColor],
  @[@"//.*|/\\*[\\s\\S]*?\\*/",UIColor.systemGrayColor]];
 else if([@[@"js",@"mjs"] containsObject:language])rules=@[
  @[@"\\b(const|let|var|function|class|new|if|else|for|of|in|while|switch|case|break|continue|return|throw|try|catch|finally|async|await|import|export|from|default|true|false|null|undefined|this|typeof|instanceof|Zenith)\\b",UIColor.secondaryLabelColor],
  @[@"\\b(Array|Object|String|Number|Boolean|Promise|Map|Set|JSON|Math|Date|Error)\\b",UIColor.secondaryLabelColor],
  @[@"\\b[0-9]+(\\.[0-9]+)?\\b",UIColor.secondaryLabelColor],
  @[@"`([^`\\\\]|\\\\.)*`|\"([^\"\\\\]|\\\\.)*\"|'([^'\\\\]|\\\\.)*'",UIColor.secondaryLabelColor],
  @[@"//.*|/\\*[\\s\\S]*?\\*/",UIColor.systemGrayColor]];
 else if([language isEqual:@"json"])rules=@[
  @[@"\"([^\"\\\\]|\\\\.)*\"(?=\\s*:)",UIColor.secondaryLabelColor],
  @[@"\\b(true|false|null)\\b|\\b[0-9]+(\\.[0-9]+)?\\b",UIColor.secondaryLabelColor],
  @[@"\"([^\"\\\\]|\\\\.)*\"",UIColor.secondaryLabelColor]];
 else if([language isEqual:@"html"])rules=@[
  @[@"<!--([\\s\\S]*?)-->",UIColor.systemGrayColor],
  @[@"</?[A-Za-z][A-Za-z0-9:-]*|/?>",UIColor.secondaryLabelColor],
  @[@"\\b[A-Za-z_:][-A-Za-z0-9_:.]*(?=\\s*=)",UIColor.secondaryLabelColor],
  @[@"\"([^\"\\\\]|\\\\.)*\"|'([^'\\\\]|\\\\.)*'",UIColor.secondaryLabelColor]];
 else if([language isEqual:@"css"])rules=@[
  @[@"[^{}]+(?=\\s*\\{)",UIColor.secondaryLabelColor],
  @[@"\\b[a-zA-Z-]+(?=\\s*:)",UIColor.secondaryLabelColor],
  @[@"#[0-9A-Fa-f]{3,8}\\b|\\b[0-9]+(?:\\.[0-9]+)?(?:px|em|rem|vh|vw|%)?\\b",UIColor.secondaryLabelColor],
  @[@"\"([^\"\\\\]|\\\\.)*\"|'([^'\\\\]|\\\\.)*'",UIColor.secondaryLabelColor],
  @[@"/\\*[\\s\\S]*?\\*/",UIColor.systemGrayColor]];
 else rules=@[
  @[@"(?m)^\\s*#.*$",UIColor.secondaryLabelColor],
  @[@"\\b(if|else|for|while|do|switch|case|break|continue|return|void|int|long|short|char|float|double|bool|BOOL|YES|NO|nil|NULL|self|super|new|class|struct|enum|typedef|static|const|extern|@interface|@implementation|@end|@property|@synthesize|@selector|@protocol|@autoreleasepool|import|include)\\b",UIColor.secondaryLabelColor],
  @[@"\\b(NSString|NSMutableString|NSArray|NSMutableArray|NSDictionary|NSMutableDictionary|NSData|NSError|NSURL|UIView|UIViewController|UIButton|UILabel|UIColor|UIFont|NSUInteger|NSInteger|CGFloat|CGRect|CGPoint|CGSize|id|instancetype)\\b",UIColor.secondaryLabelColor],
  @[@"\\b[0-9]+(\\.[0-9]+)?\\b",UIColor.secondaryLabelColor],
  @[@"@?\"([^\"\\\\]|\\\\.)*\"",UIColor.secondaryLabelColor],
  @[@"'([^'\\\\]|\\\\.)*'",UIColor.secondaryLabelColor],
  @[@"//.*",UIColor.systemGrayColor],
  @[@"/\\*[\\s\\S]*?\\*/",UIColor.systemGrayColor]];
 for(NSArray *rule in rules){NSRegularExpression *regex=[NSRegularExpression regularExpressionWithPattern:rule[0] options:0 error:nil];
  [regex enumerateMatchesInString:text options:0 range:NSMakeRange(0,text.length) usingBlock:^(NSTextCheckingResult *result,NSMatchingFlags flags,BOOL *stop){[attr addAttribute:NSForegroundColorAttributeName value:rule[1] range:result.range];}];}
 if(sel.location<=text.length){NSRange lineRange=[text lineRangeForRange:NSMakeRange(MIN(sel.location,text.length),0)];if(lineRange.length)[attr addAttribute:NSBackgroundColorAttributeName value:[UIColor colorWithWhite:1 alpha:0.07] range:lineRange];}
 for(NSValue *value in self.matches){NSRange range=value.rangeValue;if(NSMaxRange(range)<=text.length)[attr addAttribute:NSBackgroundColorAttributeName value:[UIColor.secondaryLabelColor colorWithAlphaComponent:0.55] range:range];}
 self.editor.attributedText=attr;self.editor.selectedRange=sel;self.editor.contentOffset=offset;}
-(void)pushUndo{NSDictionary *state=@{@"text":self.editor.text?:@"",@"location":@(self.editor.selectedRange.location),@"length":@(self.editor.selectedRange.length)};
 if([self.undoStack.lastObject[@"text"] isEqual:state[@"text"]])return;
 [self.undoStack addObject:state];if(self.undoStack.count>60)[self.undoStack removeObjectAtIndex:0];[self.redoStack removeAllObjects];self.lastSnapshot=NSDate.date;}
-(void)restoreState:(NSDictionary *)state{self.editor.text=state[@"text"];NSUInteger loc=[state[@"location"] unsignedIntegerValue];NSUInteger len=[state[@"length"] unsignedIntegerValue];if(loc>self.editor.text.length)loc=self.editor.text.length;if(loc+len>self.editor.text.length)len=self.editor.text.length-loc;self.editor.selectedRange=NSMakeRange(loc,len);self.dirty=YES;[self refreshAll];[self searchChanged];[self notifyTextChanged];}
-(void)replaceRange:(NSRange)range withText:(NSString *)text{text=text?:@"";NSUInteger textLength=self.editor.text.length;if(range.location>textLength)range.location=textLength;if(range.length>textLength-range.location)range.length=textLength-range.location;[self pushUndo];NSMutableString *all=[self.editor.text mutableCopy];[all replaceCharactersInRange:range withString:text];self.editor.text=all;self.editor.selectedRange=NSMakeRange(range.location+text.length,0);self.dirty=YES;[self refreshAll];[self searchChanged];[self notifyTextChanged];}
-(void)insertText:(NSString *)text{[self replaceRange:self.editor.selectedRange withText:text];}
-(NSRange)currentLineRange{NSString *text=self.editor.text;NSUInteger loc=MIN(self.editor.selectedRange.location,text.length);return [text lineRangeForRange:NSMakeRange(loc,0)];}
-(BOOL)saveFile{if(!self.dirty)return YES;NSError *error=nil;BOOL ok=[self.editor.text writeToFile:self.filePath atomically:YES encoding:NSUTF8StringEncoding error:&error];
 if(ok){self.dirty=NO;[self updateStatus];if(self.onFileSaved)self.onFileSaved(self.editor.text?:@"");}else{[self showAlert:@"تعذر الحفظ" message:error.localizedDescription?:@"حدث خطأ أثناء حفظ الملف."];}return ok;}
-(void)showAlert:(NSString *)title message:(NSString *)message{UIAlertController *alert=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];[alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleDefault handler:nil]];[self presentViewController:alert animated:YES completion:nil];}
-(void)toolTapped:(UIButton *)sender{NSRange sel=self.editor.selectedRange;NSString *text=self.editor.text?:@"";
 // Clamp a stale selection instead of silently doing nothing (or crashing
 // in substringWithRange:) after the text changed under it.
 if(sel.location>text.length)sel=NSMakeRange(text.length,0);
 if(sel.length>text.length-sel.location)sel.length=text.length-sel.location;
 switch(sender.tag){
  case 1:self.searchVisible=!self.searchVisible;self.searchBar.hidden=!self.searchVisible;[self.view setNeedsLayout];if(self.searchVisible)[self.searchField becomeFirstResponder];else[self.editor becomeFirstResponder];break;
  // selectAll: is a no-op unless the text view is first responder, which
  // it often is not right after opening the embedded editor.
  case 2:[self.editor becomeFirstResponder];[self.editor selectAll:nil];break;
  case 3:if(sel.length){UIPasteboard.generalPasteboard.string=[text substringWithRange:sel];self.editor.selectedRange=sel;self.statusLabel.text=@"تم النسخ";}else self.statusLabel.text=@"حدّد نصاً أولاً ثم انسخ";break;
  case 4:if(sel.length){UIPasteboard.generalPasteboard.string=[text substringWithRange:sel];[self replaceRange:sel withText:@""];[self.editor becomeFirstResponder];}else self.statusLabel.text=@"حدّد نصاً أولاً ثم قص";break;
  case 5:{NSString *paste=UIPasteboard.generalPasteboard.string;if(paste.length){[self insertText:paste];[self.editor becomeFirstResponder];}else self.statusLabel.text=@"الحافظة فارغة";}break;
  case 6:if(sel.length){[self replaceRange:sel withText:@""];[self.editor becomeFirstResponder];}else self.statusLabel.text=@"حدّد نصاً أولاً ثم احذف";break;
  case 7:if(self.undoStack.count){[self.redoStack addObject:@{@"text":text,@"location":@(sel.location),@"length":@(sel.length)}];NSDictionary *state=self.undoStack.lastObject;[self.undoStack removeLastObject];[self restoreState:state];}else self.statusLabel.text=@"لا يوجد تراجع";break;
  case 8:if(self.redoStack.count){[self.undoStack addObject:@{@"text":text,@"location":@(sel.location),@"length":@(sel.length)}];NSDictionary *state=self.redoStack.lastObject;[self.redoStack removeLastObject];[self restoreState:state];}else self.statusLabel.text=@"لا توجد إعادة";break;
  case 9:[self askGoToLine];break;
  case 10:[self toggleComment];break;
  case 11:{NSRange line=[self currentLineRange];NSString *content=[text substringWithRange:line];if(![content hasSuffix:@"\n"])content=[content stringByAppendingString:@"\n"];[self replaceRange:NSMakeRange(NSMaxRange(line),0) withText:content];}break;
  case 12:[self replaceRange:[self currentLineRange] withText:@""];break;
  case 13:[self moveLineUp:YES];break;
  case 14:[self moveLineUp:NO];break;
  case 15:[self indentLines:YES];break;
  case 16:[self indentLines:NO];break;
  case 17:[self showSnippets];break;
  case 18:[self askProjectSearch];break;
  case 19:self.fontSize=MIN(28,self.fontSize+1);[self applyFont];[self refreshAll];break;
  case 20:self.fontSize=MAX(10,self.fontSize-1);[self applyFont];[self refreshAll];break;
  case 21:self.wrap=!self.wrap;self.editor.textContainer.lineBreakMode=self.wrap?NSLineBreakByWordWrapping:NSLineBreakByClipping;self.editor.textContainer.widthTracksTextView=self.wrap;self.editor.textContainer.size=CGSizeMake(self.wrap?self.editor.bounds.size.width:10000,CGFLOAT_MAX);[self showAlert:@"التفاف الأسطر" message:self.wrap?@"تم تفعيل التفاف الأسطر.":@"تم إيقاف التفاف الأسطر."];break;
  case 22:[self askRename];break;
  case 23:{if(self.dirty)[self saveFile];UIActivityViewController *share=[[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:self.filePath]] applicationActivities:nil];share.popoverPresentationController.sourceView=sender;[self presentViewController:share animated:YES completion:nil];}break;
  case 24:if(text.length){UIPasteboard.generalPasteboard.string=text;self.statusLabel.text=@"تم نسخ الكل";}else self.statusLabel.text=@"الملف فارغ";break;
  case 25:[self confirmDeleteAll];break;
 }}
-(void)toggleComment{NSRange lineRange=[self currentLineRange];NSString *content=[self.editor.text substringWithRange:lineRange];NSString *trimmed=[content stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];if([trimmed hasPrefix:@"//"]){NSRange r=[content rangeOfString:@"//"];NSMutableString *changed=[content mutableCopy];[changed deleteCharactersInRange:NSMakeRange(r.location,2)];[self replaceRange:lineRange withText:changed];}else{[self replaceRange:NSMakeRange(lineRange.location,0) withText:@"// "];}}
-(void)moveLineUp:(BOOL)up{NSString *text=self.editor.text;NSRange line=[self currentLineRange];
 if(up){if(line.location==0)return;NSRange previous=[text lineRangeForRange:NSMakeRange(line.location-1,0)];NSString *a=[text substringWithRange:previous];NSString *b=[text substringWithRange:line];if(![b hasSuffix:@"\n"])b=[b stringByAppendingString:@"\n"];[self replaceRange:NSUnionRange(previous,line) withText:[b stringByAppendingString:a]];self.editor.selectedRange=NSMakeRange(previous.location,0);}
 else{if(NSMaxRange(line)>=text.length)return;NSRange next=[text lineRangeForRange:NSMakeRange(NSMaxRange(line),0)];NSString *a=[text substringWithRange:line];NSString *b=[text substringWithRange:next];if(![a hasSuffix:@"\n"])a=[a stringByAppendingString:@"\n"];[self replaceRange:NSUnionRange(line,next) withText:[b stringByAppendingString:a]];self.editor.selectedRange=NSMakeRange(line.location+b.length,0);}}
-(void)indentLines:(BOOL)indent{NSRange sel=self.editor.selectedRange;NSRange lines=[self.editor.text lineRangeForRange:sel];NSString *content=[self.editor.text substringWithRange:lines];NSArray *parts=[content componentsSeparatedByString:@"\n"];NSMutableArray *changed=[NSMutableArray array];
 for(NSString *part in parts){if(indent)[changed addObject:[@"    " stringByAppendingString:part]];else if([part hasPrefix:@"    "])[changed addObject:[part substringFromIndex:4]];else if([part hasPrefix:@"\t"])[changed addObject:[part substringFromIndex:1]];else[changed addObject:part];}
 [self replaceRange:lines withText:[changed componentsJoinedByString:@"\n"]];}
-(void)askGoToLine{UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"الانتقال إلى سطر" message:nil preferredStyle:UIAlertControllerStyleAlert];
 [alert addTextFieldWithConfigurationHandler:^(UITextField *field){field.keyboardType=UIKeyboardTypeNumberPad;field.placeholder=@"رقم السطر";}];
 [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
 [alert addAction:[UIAlertAction actionWithTitle:@"انتقال" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self goToLine:[alert.textFields.firstObject.text integerValue]];}]];
 [self presentViewController:alert animated:YES completion:nil];}
-(void)goToLine:(NSUInteger)line{if(line<1)line=1;NSArray *parts=[self.editor.text componentsSeparatedByString:@"\n"];NSUInteger offset=0;for(NSUInteger i=1;i<line&&i<=parts.count;i++)offset+=[parts[i-1] length]+1;if(offset>self.editor.text.length)offset=self.editor.text.length;self.editor.selectedRange=NSMakeRange(offset,0);[self.editor scrollRangeToVisible:NSMakeRange(offset,0)];[self.editor becomeFirstResponder];[self updateStatus];}
-(void)showSnippets{NSDictionary *snippets=@{
 @"UIViewController":@"@interface MyViewController : UIViewController\n@end\n\n@implementation MyViewController\n- (void)viewDidLoad {\n    [super viewDidLoad];\n    self.view.backgroundColor = UIColor.systemBackgroundColor;\n}\n@end\n",
 @"UIButton":@"UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];\n[button setTitle:@\"اضغط\" forState:UIControlStateNormal];\nbutton.tintColor = UIColor.secondaryLabelColor;\n[button addTarget:self action:@selector(buttonTapped:) forControlEvents:UIControlEventTouchUpInside];\n[self.view addSubview:button];\n",
 @"UIAlertController":@"UIAlertController *alert = [UIAlertController alertControllerWithTitle:@\"العنوان\" message:@\"الرسالة\" preferredStyle:UIAlertControllerStyleAlert];\n[alert addAction:[UIAlertAction actionWithTitle:@\"حسناً\" style:UIAlertActionStyleDefault handler:nil]];\n[self presentViewController:alert animated:YES completion:nil];\n",
 @"NSURLSession":@"NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithURL:[NSURL URLWithString:@\"https://example.com\"] completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {\n    if (error) { return; }\n}];\n[task resume];\n",
 @"تعديل CGRect":@"CGRect frame = view.frame;\nframe.origin.x += 10;\nview.frame = frame;\n",
 @"تجنب تعارض الأسماء":@"// عند تعارض اسم المتغير أو الخاصية أو الدالة: أعد تسمية ivar/property/method بشكل واضح.\n// مثال لتعيين struct: CGRect frame = view.frame; frame.origin.x = 10; view.frame = frame;\n",
 @"property":@"@property (nonatomic, strong) NSString *name;\n"};
 UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"مقتطفات UIKit وObjective-C" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
 for(NSString *name in snippets.allKeys)[sheet addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self insertText:snippets[name]];}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
 sheet.popoverPresentationController.sourceView=self.toolbar;[self presentViewController:sheet animated:YES completion:nil];}
-(void)askRename{if(self.embedded&&[@[@"MobileCompiler.json",@"control"] containsObject:self.filePath.lastPathComponent]){[self showAlert:@"اسم ثابت" message:@"يعتمد البناء على اسم هذا الملف، عدّل محتواه فقط."];return;}UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"إعادة تسمية الملف" message:nil preferredStyle:UIAlertControllerStyleAlert];
 [alert addTextFieldWithConfigurationHandler:^(UITextField *field){field.text=self.filePath.lastPathComponent;}];
 [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
 [alert addAction:[UIAlertAction actionWithTitle:@"إعادة تسمية" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
  NSString *name=[alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if(!name.length||[name containsString:@"/"]||[name isEqual:@"."]||[name isEqual:@".."]){[self showAlert:@"اسم غير صالح" message:@"أدخل اسم ملف صحيحاً دون مسار."];return;}
  if(self.dirty)[self saveFile];NSString *destination=[self.filePath.stringByDeletingLastPathComponent stringByAppendingPathComponent:name];
  NSError *error=nil;if([NSFileManager.defaultManager fileExistsAtPath:destination]||![NSFileManager.defaultManager moveItemAtPath:self.filePath toPath:destination error:&error]){[self showAlert:@"تعذرت إعادة التسمية" message:error.localizedDescription?:@"يوجد ملف بهذا الاسم."];return;}
  self.filePath=destination;[self updateStatus];if(self.onFileRenamed)self.onFileRenamed(destination);}]];
 [self presentViewController:alert animated:YES completion:nil];}
-(void)askProjectSearch{UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"بحث في المشروع" message:nil preferredStyle:UIAlertControllerStyleAlert];
 [alert addTextFieldWithConfigurationHandler:^(UITextField *field){field.placeholder=@"نص البحث";}];
 [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
 [alert addAction:[UIAlertAction actionWithTitle:@"بحث" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self projectSearch:alert.textFields.firstObject.text];}]];
 [self presentViewController:alert animated:YES completion:nil];}
-(void)projectSearch:(NSString *)query{query=[query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(!query.length||!self.projectPath.length)return;
 NSMutableArray *results=[NSMutableArray array];NSFileManager *fm=NSFileManager.defaultManager;NSDirectoryEnumerator *en=[fm enumeratorAtPath:self.projectPath];NSString *relative;
 while((relative=[en nextObject])&&results.count<50){NSArray *parts=relative.pathComponents;BOOL skip=NO;for(NSString *part in parts)if([part isEqual:@"Output"]||[part isEqual:@".ipa-build"]||[part isEqual:@".git"]||[part hasPrefix:@"."])skip=YES;if(skip){[en skipDescendants];continue;}
  if(![@[@"m",@"mm",@"h",@"hpp",@"c",@"cpp",@"cc",@"cxx",@"cp",@"c++",@"x",@"xm",@"json",@"plist",@"txt",@"swift",@"dart",@"js",@"mjs",@"html",@"css"] containsObject:relative.pathExtension.lowercaseString])continue;
  NSString *full=[self.projectPath stringByAppendingPathComponent:relative];NSString *content=[NSString stringWithContentsOfFile:full encoding:NSUTF8StringEncoding error:nil];if(!content)continue;
  NSArray *lines=[content componentsSeparatedByString:@"\n"];
  for(NSUInteger i=0;i<lines.count&&results.count<50;i++)if([lines[i] rangeOfString:query options:NSCaseInsensitiveSearch].location!=NSNotFound)[results addObject:@{@"path":full,@"relative":relative,@"line":@(i+1)}];}
 if(!results.count){[self showAlert:@"بحث في المشروع" message:@"لا توجد نتائج."];return;}
 UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"نتائج بحث المشروع" message:[NSString stringWithFormat:@"%lu نتيجة",(unsigned long)results.count] preferredStyle:UIAlertControllerStyleActionSheet];
 for(NSDictionary *result in results)[sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@:%@",result[@"relative"],result[@"line"]] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
  if([result[@"path"] isEqual:self.filePath])[self goToLine:[result[@"line"] unsignedIntegerValue]];
  else{IPAProEditorViewController *editor=[[IPAProEditorViewController alloc] initWithFilePath:result[@"path"] projectPath:self.projectPath];[self.navigationController pushViewController:editor animated:YES];dispatch_async(dispatch_get_main_queue(),^{[editor goToLine:[result[@"line"] unsignedIntegerValue]];});}}]];
 [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
 sheet.popoverPresentationController.sourceView=self.toolbar;[self presentViewController:sheet animated:YES completion:nil];}
-(void)searchChanged{NSString *query=self.searchField.text;NSMutableArray *found=[NSMutableArray array];
 if(query.length){NSRange range=NSMakeRange(0,self.editor.text.length);while(range.length){NSRange match=[self.editor.text rangeOfString:query options:NSCaseInsensitiveSearch range:range];if(match.location==NSNotFound)break;[found addObject:[NSValue valueWithRange:match]];NSUInteger next=NSMaxRange(match);if(next>=self.editor.text.length)break;range=NSMakeRange(next,self.editor.text.length-next);}}
 self.matches=found;if(self.matchIndex>=(NSInteger)found.count)self.matchIndex=found.count-1;
 self.countLabel.text=[NSString stringWithFormat:@"%lu",(unsigned long)found.count];[self highlight];}
-(void)selectMatch:(NSInteger)index{if(!self.matches.count)return;if(index<0)index=self.matches.count-1;if(index>=(NSInteger)self.matches.count)index=0;self.matchIndex=index;NSRange range=[self.matches[index] rangeValue];self.editor.selectedRange=range;[self.editor scrollRangeToVisible:range];[self.editor becomeFirstResponder];[self updateStatus];}
-(void)searchTapped:(UIButton *)sender{
 if(sender.tag==101)[self selectMatch:self.matchIndex-1];
 else if(sender.tag==102)[self selectMatch:self.matchIndex+1];
 else if(sender.tag==103){NSRange sel=self.editor.selectedRange;NSString *query=self.searchField.text;
  if(sel.length&&[[self.editor.text substringWithRange:sel] caseInsensitiveCompare:query]==NSOrderedSame){[self replaceRange:sel withText:self.replaceField.text?:@""];[self selectMatch:self.matchIndex];}
  else [self selectMatch:self.matchIndex+1];}
 else if(sender.tag==104){NSString *query=self.searchField.text;if(!query.length||!self.matches.count)return;NSUInteger count=self.matches.count;
  NSString *changed=[self.editor.text stringByReplacingOccurrencesOfString:query withString:self.replaceField.text?:@"" options:NSCaseInsensitiveSearch range:NSMakeRange(0,self.editor.text.length)];
  [self pushUndo];self.editor.text=changed;self.dirty=YES;[self refreshAll];[self searchChanged];[self notifyTextChanged];[self showAlert:@"استبدال الكل" message:[NSString stringWithFormat:@"تم استبدال %lu نتيجة.",(unsigned long)count]];}}
-(BOOL)textFieldShouldReturn:(UITextField *)textField{if(textField==self.searchField)[self selectMatch:self.matchIndex+1];[textField resignFirstResponder];return YES;}
-(BOOL)textView:(UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text{
 if(!self.lastSnapshot||[NSDate.date timeIntervalSinceDate:self.lastSnapshot]>1.0||[text isEqual:@"\n"])[self pushUndo];
 NSDictionary *pairs=@{@"{":@"}",@"[":@"]",@"(":@")",@"\"":@"\"",@"'":@"'"};
 NSString *closing=pairs[text];
 if(closing){if(range.length){NSString *selected=[textView.text substringWithRange:range];[self replaceRange:range withText:[NSString stringWithFormat:@"%@%@%@",text,selected,closing]];textView.selectedRange=NSMakeRange(range.location+1,selected.length);}
  else{[self replaceRange:range withText:[text stringByAppendingString:closing]];textView.selectedRange=NSMakeRange(range.location+1,0);}return NO;}
 if(text.length==1&&[@"}] )\"'" containsString:text]&&range.length==0&&range.location<textView.text.length&&[[textView.text substringWithRange:NSMakeRange(range.location,1)] isEqual:text]){textView.selectedRange=NSMakeRange(range.location+1,0);return NO;}
 if([text isEqual:@""]&&range.length==1&&range.location>0&&range.location<textView.text.length){NSString *before=[textView.text substringWithRange:NSMakeRange(range.location-1,1)];NSString *after=[textView.text substringWithRange:NSMakeRange(range.location,1)];
  if([pairs[before] isEqual:after]){[self replaceRange:NSMakeRange(range.location-1,2) withText:@""];return NO;}}
 if([text isEqual:@"\n"]){NSRange line=[textView.text lineRangeForRange:NSMakeRange(range.location,0)];NSString *content=[textView.text substringWithRange:line];
  NSUInteger indentLength=0;while(indentLength<content.length&&([content characterAtIndex:indentLength]==' '||[content characterAtIndex:indentLength]=='\t'))indentLength++;
  NSString *indent=[content substringToIndex:indentLength];NSString *before=range.location>0?[textView.text substringWithRange:NSMakeRange(range.location-1,1)]:@"";
  NSString *after=range.location<textView.text.length?[textView.text substringWithRange:NSMakeRange(range.location,1)]:@"";
  if([before isEqual:@"{"]&&[after isEqual:@"}"]){[self replaceRange:range withText:[NSString stringWithFormat:@"\n%@    \n%@",indent,indent]];textView.selectedRange=NSMakeRange(range.location+1+indent.length+4,0);}
  else [self replaceRange:range withText:[NSString stringWithFormat:@"\n%@%@",indent,[before isEqual:@"{"]?@"    ":@""]];
  return NO;}
 return YES;}
-(void)textViewDidChange:(UITextView *)textView{self.dirty=YES;[self refreshAll];[self searchChanged];[self notifyTextChanged];}
-(void)textViewDidChangeSelection:(UITextView *)textView{[self updateStatus];}
-(UIMenu *)textView:(UITextView *)textView editMenuForTextInRange:(NSRange)range suggestedActions:(NSArray<UIMenuElement *> *)suggestedActions API_AVAILABLE(ios(16.0)){
 __weak typeof(self) weakSelf=self;
 UIAction *copyAll=[UIAction actionWithTitle:@"نسخ الكل" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(__kindof UIAction *action){if(textView.text.length)UIPasteboard.generalPasteboard.string=textView.text;}];
 if(!textView.text.length)copyAll.attributes=UIMenuElementAttributesDisabled;
 UIAction *selectAll=[UIAction actionWithTitle:@"تحديد الكل" image:[UIImage systemImageNamed:@"selection.pin.in.out"] identifier:nil handler:^(__kindof UIAction *action){[textView selectAll:nil];}];
 UIAction *search=[UIAction actionWithTitle:@"بحث واستبدال" image:[UIImage systemImageNamed:@"magnifyingglass"] identifier:nil handler:^(__kindof UIAction *action){[weakSelf showSearch];}];
 UIAction *deleteAll=[UIAction actionWithTitle:@"حذف الكل" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(__kindof UIAction *action){[weakSelf confirmDeleteAll];}];
 deleteAll.attributes=textView.editable&&textView.text.length?UIMenuElementAttributesDestructive:UIMenuElementAttributesDisabled;
 UIMenu *custom=[UIMenu menuWithTitle:@"" image:nil identifier:@"zenith.editor.all" options:UIMenuOptionsDisplayInline children:@[copyAll,selectAll,search,deleteAll]];
 return [UIMenu menuWithChildren:[@[custom] arrayByAddingObjectsFromArray:suggestedActions?:@[]]];
}
-(void)scrollViewDidScroll:(UIScrollView *)scrollView{if(scrollView==self.editor)self.gutter.contentOffset=CGPointMake(0,scrollView.contentOffset.y);}

-(void)confirmDeleteAll{if(!self.editor.text.length)return;UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"حذف الكل" message:@"سيُحذف محتوى الملف كاملاً. يمكنك التراجع بعد الحذف." preferredStyle:UIAlertControllerStyleAlert];
 [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
 [alert addAction:[UIAlertAction actionWithTitle:@"حذف الكل" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){[self replaceRange:NSMakeRange(0,self.editor.text.length) withText:@""];[self.editor becomeFirstResponder];}]];
 [self presentViewController:alert animated:YES completion:nil];}
-(NSString *)currentText{if(!self.isViewLoaded)return [NSString stringWithContentsOfFile:self.filePath encoding:NSUTF8StringEncoding error:nil]?:@"";return self.editor.text?:@"";}
-(void)replaceAllText:(NSString *)text{[self loadViewIfNeeded];[self replaceRange:NSMakeRange(0,self.editor.text.length) withText:text?:@""];}
-(void)showSearch{[self loadViewIfNeeded];if(!self.searchVisible){self.searchVisible=YES;self.searchBar.hidden=NO;[self.view setNeedsLayout];[self.view layoutIfNeeded];}[self.searchField becomeFirstResponder];}
-(void)focusEditor{[self loadViewIfNeeded];[self.editor becomeFirstResponder];}
-(void)resignEditor{[self.view endEditing:YES];}
-(BOOL)isEditing{return self.isViewLoaded&&self.editor.isFirstResponder;}
-(void)setEditable:(BOOL)editable{[self loadViewIfNeeded];self.editor.editable=editable;}
-(NSRange)selectedRange{return self.isViewLoaded?self.editor.selectedRange:NSMakeRange(0,0);}
-(void)setSelectedRange:(NSRange)range{[self loadViewIfNeeded];NSUInteger location=MIN(range.location,self.editor.text.length);NSUInteger length=MIN(range.length,self.editor.text.length-location);self.editor.selectedRange=NSMakeRange(location,length);}
-(CGPoint)scrollOffset{return self.isViewLoaded?self.editor.contentOffset:CGPointZero;}
-(void)setScrollOffset:(CGPoint)offset{[self loadViewIfNeeded];[self.editor setContentOffset:offset animated:NO];}

@end
