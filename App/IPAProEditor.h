#import <UIKit/UIKit.h>
@interface IPAProEditorViewController : UIViewController
@property(nonatomic,copy)NSString *filePath;
@property(nonatomic,copy)NSString *projectPath;
@property(nonatomic)BOOL embedded;
@property(nonatomic,readonly)BOOL dirty;
@property(nonatomic,copy)void (^onTextChanged)(void);
@property(nonatomic,copy)void (^onFileSaved)(NSString *text);
@property(nonatomic,copy)void (^onFileRenamed)(NSString *newPath);
-(instancetype)initWithFilePath:(NSString *)filePath projectPath:(NSString *)projectPath;
-(void)goToLine:(NSUInteger)line;
-(BOOL)saveFile;
-(NSString *)currentText;
-(void)replaceAllText:(NSString *)text;
-(void)showSearch;
-(void)focusEditor;
-(void)resignEditor;
-(BOOL)isEditing;
-(void)setEditable:(BOOL)editable;
-(NSRange)selectedRange;
-(void)setSelectedRange:(NSRange)range;
-(CGPoint)scrollOffset;
-(void)setScrollOffset:(CGPoint)offset;
@end
