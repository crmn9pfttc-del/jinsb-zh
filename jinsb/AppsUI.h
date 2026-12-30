// AppsUI.h - 「应用」标签页：选择注入目标 App、管理导入的 .deb 插件。
#import <UIKit/UIKit.h>

@interface AppsViewController : UITableViewController
@end

// 当前选中的注入目标（NSUserDefaults 持久化）；bundleID 为 nil 表示桌面 SpringBoard。
NSString *apps_selected_bundle_id(void);
NSString *apps_selected_process_name(void);
NSString *apps_selected_name(void);
// 当前目标下已启用的 .deb 插件 dylib 绝对路径（多个可同时启用）。
NSArray<NSString *> *apps_enabled_dylib_paths(void);
