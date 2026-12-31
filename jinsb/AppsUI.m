// AppsUI.m - 「应用」标签页。
// 1) 用私有 API LSApplicationWorkspace 拉取已安装 App，点选设为注入目标（也可切回桌面 SpringBoard）。
// 2) 导入 .deb 插件（自己解析 ar + tar + gzip），提取 MobileSubstrate 的 dylib 与 Filter，
//    可对当前目标逐个开关（多个同时启用）、左滑移除。
// .deb 的 dylib 真正执行是实验性的：注入时由 Inject.m 通过远程调用在目标进程里尝试 dlopen，
// 但 dylib 位于 jinsb 自己的容器里，目标 App 的沙盒大概率读不到，且签名/库校验也可能拒绝，
// 失败原因会写进日志。详见 README。
#import "AppsUI.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <zlib.h>
#include <compression.h>
#include <string.h>

extern void app_log(const char *line);            // ViewController.m
static void alog(NSString *s) { app_log(s.UTF8String); }

static NSString *const kTargetBundle = @"jinsb.target.bundleID";
static NSString *const kTargetProcess = @"jinsb.target.processName";
static NSString *const kTargetName = @"jinsb.target.name";
static NSString *const kDebEnabled = @"jinsb.deb.enabledByBundle";   // { bundleID: [package, ...] }
static NSString *const kSpringBoardID = @"com.apple.springboard";
static NSString *const kManualApps = @"jinsb.manualApps";

NSString *apps_selected_bundle_id(void) { return [NSUserDefaults.standardUserDefaults stringForKey:kTargetBundle]; }
NSString *apps_selected_process_name(void) { return [NSUserDefaults.standardUserDefaults stringForKey:kTargetProcess]; }
NSString *apps_selected_name(void) { return [NSUserDefaults.standardUserDefaults stringForKey:kTargetName]; }

static NSString *docs_dir(void) { return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject; }
static NSString *deb_root(void) { return [docs_dir() stringByAppendingPathComponent:@"DebPlugins"]; }

// ---------------- .deb 插件记录 ----------------
// 每条记录是 Documents/DebPlugins/<package>/metadata.json 的内容：
// { package, name, version, description, dylibs: [相对路径], filters: [Bundle ID] }
static NSArray<NSDictionary *> *deb_plugins(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *dir in [NSFileManager.defaultManager contentsOfDirectoryAtPath:deb_root() error:nil]) {
        NSData *d = [NSData dataWithContentsOfFile:[[deb_root() stringByAppendingPathComponent:dir] stringByAppendingPathComponent:@"metadata.json"]];
        NSDictionary *meta = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        if ([meta isKindOfClass:NSDictionary.class] && meta[@"package"]) [out addObject:meta];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [(a[@"name"] ?: a[@"package"]) localizedCompare:(b[@"name"] ?: b[@"package"])]; }];
    return out;
}
static NSMutableDictionary *deb_enabled_map(void) {
    NSDictionary *m = [NSUserDefaults.standardUserDefaults dictionaryForKey:kDebEnabled];
    return m ? [m mutableCopy] : [NSMutableDictionary dictionary];
}
static BOOL deb_enabled(NSString *package, NSString *bundleID) {
    return [deb_enabled_map()[bundleID ?: kSpringBoardID] containsObject:package];
}
static void deb_set_enabled(NSString *package, NSString *bundleID, BOOL on) {
    NSMutableDictionary *map = deb_enabled_map(); NSString *key = bundleID ?: kSpringBoardID;
    NSMutableArray *list = [map[key] mutableCopy] ?: [NSMutableArray array];
    if (on && ![list containsObject:package]) [list addObject:package];
    if (!on) [list removeObject:package];
    map[key] = list; [NSUserDefaults.standardUserDefaults setObject:map forKey:kDebEnabled];
}
NSArray<NSString *> *apps_enabled_dylib_paths(void) {
    NSString *bid = apps_selected_bundle_id() ?: kSpringBoardID;
    NSArray *enabled = deb_enabled_map()[bid] ?: @[];
    NSMutableArray *paths = [NSMutableArray array];
    for (NSDictionary *meta in deb_plugins()) {
        if (![enabled containsObject:meta[@"package"]]) continue;
        for (NSString *rel in meta[@"dylibs"])
            [paths addObject:[[deb_root() stringByAppendingPathComponent:meta[@"package"]] stringByAppendingPathComponent:rel]];
    }
    return paths;
}

// ---------------- ar / tar / gzip 解析（.deb） ----------------
static NSData *gunzip(NSData *in) {
    z_stream zs; memset(&zs, 0, sizeof zs);
    if (inflateInit2(&zs, 31) != Z_OK) return nil;          // 31 = gzip 头
    zs.next_in = (Bytef *)in.bytes; zs.avail_in = (uInt)in.length;
    NSMutableData *out = [NSMutableData dataWithLength:MAX(in.length * 4, 65536)];
    int rc; do {
        if (zs.total_out >= out.length) out.length *= 2;
        zs.next_out = (Bytef *)out.mutableBytes + zs.total_out;
        zs.avail_out = (uInt)(out.length - zs.total_out);
        rc = inflate(&zs, Z_NO_FLUSH);
    } while (rc == Z_OK);
    out.length = zs.total_out; inflateEnd(&zs);
    return (rc == Z_STREAM_END || rc == Z_OK) ? out : nil;
}
static NSData *unxz(NSData *in) {
    compression_stream stream; memset(&stream, 0, sizeof stream);
    if (compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZMA) != COMPRESSION_STATUS_OK) return nil;
    stream.src_ptr = in.bytes; stream.src_size = in.length;
    NSMutableData *out = [NSMutableData dataWithLength:MAX(in.length * 4, 65536)];
    compression_status status;
    NSUInteger total = 0;
    do {
        if (total >= out.length) out.length *= 2;
        stream.dst_ptr = (uint8_t *)out.mutableBytes + total;
        stream.dst_size = out.length - total;
        NSUInteger before = stream.dst_size;
        status = compression_stream_process(&stream, 0);
        total += before - stream.dst_size;
    } while (status == COMPRESSION_STATUS_OK);
    compression_stream_destroy(&stream);
    if (status != COMPRESSION_STATUS_END) return nil;
    out.length = total;
    return out;
}
// tar：返回 { 路径: NSData }，只收普通文件；支持 ustar prefix 与 GNU 长名（'L' 条目）。
static NSDictionary<NSString *, NSData *> *untar(NSData *tar) {
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    const uint8_t *p = tar.bytes; NSUInteger len = tar.length, off = 0; NSString *longName = nil;
    while (off + 512 <= len) {
        const uint8_t *h = p + off;
        if (!h[0]) break;                                    // 结束块
        char name[101] = {0}, prefix[156] = {0}, sizeStr[13] = {0};
        memcpy(name, h, 100); memcpy(sizeStr, h + 124, 12); memcpy(prefix, h + 345, 155);
        unsigned long long size = strtoull(sizeStr, NULL, 8);
        char type = h[156];
        off += 512;
        if (off + size > len) break;
        NSData *body = [NSData dataWithBytes:p + off length:(NSUInteger)size];
        NSString *path = longName ?: (prefix[0] ? [NSString stringWithFormat:@"%s/%s", prefix, name]
                                                : [NSString stringWithUTF8String:name]);
        longName = nil;
        if (type == 'L') longName = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
        else if (type == '0' || type == 0) files[path] = body;
        off += ((size + 511) / 512) * 512;
    }
    return files;
}
// 解开 .deb 里的一层 tar 成员（.tar / .tar.gz 支持；xz/bz2/zst 明确报错）。
static NSDictionary *deb_tar_member(NSDictionary<NSString *, NSData *> *ar, NSString *base, NSString **err) {
    for (NSString *name in ar) {
        if (![name hasPrefix:base]) continue;
        NSString *ext = [name substringFromIndex:base.length];
        NSData *raw = ar[name];
        if ([ext isEqualToString:@".tar"]) return untar(raw);
        if ([ext isEqualToString:@".tar.gz"]) { NSData *d = gunzip(raw);
            if (!d) { *err = @"gzip 解压失败，文件可能已损坏"; return nil; } return untar(d); }
        if ([ext isEqualToString:@".tar.xz"]) { NSData *d = unxz(raw);
            if (!d) { *err = @"xz 解压失败，文件可能已损坏"; return nil; } return untar(d); }
        *err = [NSString stringWithFormat:@"不支持的 .deb 压缩格式 %@（支持未压缩、gzip、xz；bz2/zst 请先转成 gzip）", ext];
        return nil;
    }
    *err = [NSString stringWithFormat:@"这个 .deb 里没有 %@，不是有效的插件包", base];
    return nil;
}
// 导入一个 .deb 文件；成功返回 nil，失败返回中文错误说明。
static NSString *deb_import(NSURL *url) {
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (!data) return @"读不到这个文件";
    const uint8_t *p = data.bytes;
    if (data.length < 8 || memcmp(p, "!<arch>\n", 8)) return @"不是 .deb 文件（缺少 ar 归档头）";
    NSMutableDictionary<NSString *, NSData *> *ar = [NSMutableDictionary dictionary];
    NSUInteger off = 8;
    while (off + 60 <= data.length) {
        const uint8_t *h = p + off;
        char name[17] = {0}, sizeStr[11] = {0};
        memcpy(name, h, 16); memcpy(sizeStr, h + 48, 10);
        unsigned long long size = strtoull(sizeStr, NULL, 10);
        off += 60;
        if (off + size > data.length) return @".deb 文件已损坏（成员大小超出文件）";
        NSString *member = [[NSString stringWithUTF8String:name] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([member hasSuffix:@"/"]) member = [member substringToIndex:member.length - 1];
        ar[member] = [NSData dataWithBytes:p + off length:(NSUInteger)size];
        off += size + (size & 1);
    }
    NSString *err = nil;
    NSDictionary *controlTar = deb_tar_member(ar, @"control", &err); if (!controlTar) return err;
    NSDictionary *dataTar = deb_tar_member(ar, @"data", &err); if (!dataTar) return err;
    // control 字段
    NSMutableDictionary *control = [NSMutableDictionary dictionary];
    for (NSString *path in controlTar) {
        if (![[path lastPathComponent] isEqualToString:@"control"]) continue;
        NSString *text = [[NSString alloc] initWithData:controlTar[path] encoding:NSUTF8StringEncoding];
        NSString *key = nil;
        for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
            if ([line hasPrefix:@" "] || [line hasPrefix:@"\t"]) {          // 续行
                if (key) control[key] = [control[key] stringByAppendingFormat:@" %@", [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
                continue; }
            NSRange colon = [line rangeOfString:@": "];
            if (colon.location == NSNotFound) continue;
            key = [line substringToIndex:colon.location];
            control[key] = [line substringFromIndex:colon.location + 2];
        }
    }
    NSString *package = control[@"Package"];
    if (!package.length) return @"control 里没有 Package 字段，不是有效的插件包";
    // 提取 MobileSubstrate 的 dylib 与 Filter plist
    NSString *dir = [deb_root() stringByAppendingPathComponent:package];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableArray *dylibs = [NSMutableArray array], *filters = [NSMutableArray array];
    for (NSString *path in dataTar) {
        NSString *clean = [path hasPrefix:@"./"] ? [path substringFromIndex:2] : path;
        if (![clean containsString:@"Library/MobileSubstrate/DynamicLibraries/"]) continue;
        NSString *file = clean.lastPathComponent;
        if ([file hasSuffix:@".dylib"]) {
            if ([dataTar[path] writeToFile:[dir stringByAppendingPathComponent:file] atomically:YES]) [dylibs addObject:file];
        } else if ([file hasSuffix:@".plist"]) {
            [dataTar[path] writeToFile:[dir stringByAppendingPathComponent:file] atomically:YES];
            NSDictionary *plist = [NSPropertyListSerialization propertyListWithData:dataTar[path] options:0 format:nil error:nil];
            for (NSString *bid in plist[@"Filter"][@"Bundles"] ?: @[]) if (![filters containsObject:bid]) [filters addObject:bid];
        }
    }
    if (!dylibs.count) return @"这个 .deb 里没有 MobileSubstrate 插件（Library/MobileSubstrate/DynamicLibraries/*.dylib），无法注入";
    NSDictionary *meta = @{ @"package": package, @"name": control[@"Name"] ?: package,
        @"version": control[@"Version"] ?: @"", @"description": control[@"Description"] ?: @"",
        @"dylibs": dylibs, @"filters": filters };
    NSData *json = [NSJSONSerialization dataWithJSONObject:meta options:NSJSONWritingPrettyPrinted error:nil];
    [json writeToFile:[dir stringByAppendingPathComponent:@"metadata.json"] atomically:YES];
    alog([NSString stringWithFormat:@"[DEB] 已导入 %@（%@），dylib %lu 个，Filter: %@",
          meta[@"name"], package, (unsigned long)dylibs.count, filters.count ? [filters componentsJoinedByString:@", "] : @"无"]);
    return nil;
}
static void deb_remove(NSString *package) {
    [NSFileManager.defaultManager removeItemAtPath:[deb_root() stringByAppendingPathComponent:package] error:nil];
    NSMutableDictionary *map = deb_enabled_map();
    for (NSString *key in map.allKeys) { NSMutableArray *l = [map[key] mutableCopy]; [l removeObject:package]; map[key] = l; }
    [NSUserDefaults.standardUserDefaults setObject:map forKey:kDebEnabled];
    alog([NSString stringWithFormat:@"[DEB] 已移除插件 %@", package]);
}

// ---------------- 已安装 App（私有 API，动态调用） ----------------
static id call0(id obj, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    return [obj respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(obj, s) : nil;
}
static NSArray<NSDictionary *> *installed_apps(void) {
    Class ws = NSClassFromString(@"LSApplicationWorkspace");
    id workspace = call0(ws, @"defaultWorkspace");
    NSArray *proxies = nil;
    for (NSString *sel in @[@"allInstalledApplications", @"allApplications", @"installedApplications"]) {
        proxies = call0(workspace, sel);
        alog([NSString stringWithFormat:@"[APP] %@ 返回 %lu 个", sel, (unsigned long)proxies.count]);
        if (proxies.count) break;
    }
    NSMutableArray *apps = [NSMutableArray array];
    NSString *selfID = NSBundle.mainBundle.bundleIdentifier;
    for (id proxy in proxies ?: @[]) {
        NSString *bid = call0(proxy, @"bundleIdentifier");
        if (!bid.length || [bid isEqualToString:selfID]) continue;
        NSString *name = call0(proxy, @"localizedName") ?: call0(proxy, @"itemName") ?: bid;
        NSString *exec = call0(proxy, @"bundleExecutable");
        if (!exec.length) { NSURL *u = call0(proxy, @"bundleURL"); exec = u.lastPathComponent.stringByDeletingPathExtension; }
        NSString *type = call0(proxy, @"applicationType") ?: @"";
        [apps addObject:@{ @"name": name, @"bundleID": bid, @"process": exec ?: @"", @"type": type }];
    }
    for (NSDictionary *m in [NSUserDefaults.standardUserDefaults arrayForKey:kManualApps] ?: @[]) {
        if (![m[@"bundleID"] length]) continue;
        BOOL dup = NO;
        for (NSDictionary *a in apps) if ([a[@"bundleID"] isEqualToString:m[@"bundleID"]]) { dup = YES; break; }
        if (!dup) [apps addObject:@{ @"name": m[@"name"] ?: m[@"bundleID"], @"bundleID": m[@"bundleID"], @"process": m[@"process"] ?: @"", @"type": @"手动" }];
    }
    NSArray *catalog = @[ @[@"微信", @"com.tencent.xin", @"WeChat"], @[@"QQ", @"com.tencent.mqq", @"QQ"], @[@"支付宝", @"com.alipay.iphoneclient", @"AlipayWallet"], @[@"淘宝", @"com.taobao.taobao4iphone", @"Taobao4iPhone"], @[@"京东", @"com.360buy.jdmobile", @"JD4iPhone"], @[@"拼多多", @"com.xunmeng.pinduoduo", @"Pinduoduo"], @[@"抖音", @"com.ss.iphone.ugc.Aweme", @"Aweme"], @[@"快手", @"com.jiangjia.gif", @"Kwai"], @[@"小红书", @"com.xingin.discover", @"discover"], @[@"微博", @"com.sina.weibo", @"Weibo"], @[@"哔哩哔哩", @"tv.danmaku.bilianime", @"bili-universal"], @[@"爱奇艺", @"com.qiyi.iphone", @"QYVideoClient"], @[@"腾讯视频", @"com.tencent.live4iphone", @"live4iphone"], @[@"优酷", @"com.youku.YouKu", @"YouKu"], @[@"网易云音乐", @"com.netease.cloudmusic", @"cloudmusic"], @[@"QQ音乐", @"com.tencent.QQMusic", @"QQMusic"], @[@"高德地图", @"com.autonavi.amap", @"amap"], @[@"百度地图", @"com.baidu.map", @"BaiduMap"], @[@"美团", @"com.meituan.imeituan", @"imeituan"], @[@"饿了么", @"me.ele.ios.eleme", @"Eleme"], @[@"滴滴出行", @"com.xiaojukeji.didi", @"didi"], @[@"闲鱼", @"com.taobao.fleamarket", @"FleaMarket"], @[@"知乎", @"com.zhihu.ios", @"Zhihu"], @[@"百度", @"com.baidu.BaiduMobile", @"BaiduMobile"], @[@"王者荣耀", @"com.tencent.smoba", @"smoba"], @[@"和平精英", @"com.tencent.tmgp.pubgmhd", @"ShadowTrackerExtra"], @[@"原神", @"com.miHoYo.GenshinImpact", @"GenshinImpact"], @[@"崩坏：星穹铁道", @"com.miHoYo.hkrpg", @"StarRail"], @[@"明日方舟", @"com.hypergryph.arknights", @"Arknights"], @[@"阴阳师", @"com.netease.onmyoji", @"onmyoji"], @[@"Telegram", @"ph.telegra.Telegraph", @"Telegram"], @[@"WhatsApp", @"net.whatsapp.WhatsApp", @"WhatsApp"], @[@"YouTube", @"com.google.ios.youtube", @"YouTube"], @[@"X", @"com.atebits.Tweetie2", @"Twitter"], @[@"Instagram", @"com.burbn.instagram", @"Instagram"], @[@"Facebook", @"com.facebook.Facebook", @"Facebook"], @[@"Safari", @"com.apple.mobilesafari", @"MobileSafari"], @[@"设置", @"com.apple.Preferences", @"Preferences"], @[@"App Store", @"com.apple.AppStore", @"AppStore"], @[@"相机", @"com.apple.camera", @"Camera"], @[@"照片", @"com.apple.mobileslideshow", @"MobileSlideshow"], @[@"时钟", @"com.apple.mobiletimer", @"MobileTimer"] ];
    for (NSArray *c in catalog) {
        BOOL dup = NO;
        for (NSDictionary *a in apps) if ([a[@"bundleID"] isEqualToString:c[1]]) { dup = YES; break; }
        if (!dup) [apps addObject:@{ @"name": c[0], @"bundleID": c[1], @"process": c[2], @"type": @"常用" }];
    }
    [apps sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCompare:b[@"name"]]; }];
    return apps;
}
static UIImage *app_icon(NSString *bundleID) {
    SEL s = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if (![UIImage respondsToSelector:s]) return nil;
    return ((id (*)(id, SEL, id, NSInteger, CGFloat))objc_msgSend)(UIImage.class, s, bundleID, 0, UIScreen.mainScreen.scale);
}

// ---------------- 「应用」标签页 ----------------
@interface AppsViewController () <UIDocumentPickerDelegate, UISearchResultsUpdating>
@end

@implementation AppsViewController { NSArray<NSDictionary *> *_apps; NSArray<NSDictionary *> *_shown; NSArray<NSDictionary *> *_debs; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"应用";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"导入 .deb" style:UIBarButtonItemStylePlain
                                                                             target:self action:@selector(importDeb)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"手动添加" style:UIBarButtonItemStylePlain target:self action:@selector(addManualApp)];
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self; search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = @"搜索应用名称或 Bundle ID";
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    _apps = installed_apps(); _shown = _apps;
    if (!_apps.count) alog(@"[APP] LSApplicationWorkspace 没返回应用列表（私有 API 在此系统上可能不可用）");
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; _apps = installed_apps(); _shown = _apps; _debs = deb_plugins(); [self.tableView reloadData]; }
- (void)updateSearchResultsForSearchController:(UISearchController *)search {
    NSString *q = search.searchBar.text.lowercaseString;
    _shown = q.length ? [_apps filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *a, id b) {
        return [((NSString *)a[@"name"]).lowercaseString containsString:q] || [((NSString *)a[@"bundleID"]).lowercaseString containsString:q]; }]] : _apps;
    [self.tableView reloadData];
}
// 分区：0 当前目标，1 .deb 插件，2 已安装应用
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? 1 : s == 1 ? MAX((NSInteger)_debs.count, 1) : MAX((NSInteger)_shown.count, 1);
}
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? @"注入目标" : s == 1 ? @".deb 插件" : @"已安装应用（点选设为目标）";
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) return apps_selected_bundle_id()
        ? @"注入前先打开目标 App，让它在后台运行，再回到日志页点「注入」。注入过程中不要杀掉目标 App。"
        : @"当前注入桌面 SpringBoard，内置插件照常工作。在下面点选一个应用即可改为注入该应用。";
    if (s == 1) return @"开关控制插件对当前目标是否启用，可多个同时启用；左滑可移除插件。注意：.deb 的 dylib 执行是实验性的——它位于 jinsb 容器内，目标 App 沙盒大概率读不到，签名校验也可能拒绝，注入日志会写明失败原因。";
    return _shown.count ? nil : @"没有拉取到应用列表（私有 API 被系统拦了）。点左上角「手动添加」，填 Bundle ID 和进程名即可。";
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (ip.section == 0) {
        NSString *bid = apps_selected_bundle_id();
        cell.textLabel.text = bid ? (apps_selected_name() ?: bid) : @"桌面 SpringBoard";
        cell.detailTextLabel.text = bid ? [NSString stringWithFormat:@"%@ · 进程 %@", bid, apps_selected_process_name() ?: @"?"]
                                        : @"默认目标，内置桌面插件注入到这里";
        cell.imageView.image = bid ? (app_icon(bid) ?: [UIImage systemImageNamed:@"app"]) : [UIImage systemImageNamed:@"iphone"];
        cell.accessoryType = UITableViewCellAccessoryCheckmark; cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (ip.section == 1) {
        if (!_debs.count) { cell.textLabel.text = @"还没有导入 .deb 插件"; cell.detailTextLabel.text = @"点右上角「导入 .deb」添加";
            cell.selectionStyle = UITableViewCellSelectionStyleNone; return cell; }
        NSDictionary *meta = _debs[ip.row];
        cell.textLabel.text = meta[@"name"];
        NSMutableArray *detail = [NSMutableArray array];
        if ([meta[@"version"] length]) [detail addObject:[@"v" stringByAppendingString:meta[@"version"]]];
        [detail addObject:[NSString stringWithFormat:@"%lu 个 dylib", (unsigned long)[meta[@"dylibs"] count]]];
        if ([meta[@"filters"] count]) [detail addObject:[@"Filter: " stringByAppendingString:[meta[@"filters"] componentsJoinedByString:@", "]]];
        cell.detailTextLabel.text = [detail componentsJoinedByString:@" · "];
        cell.imageView.image = [UIImage systemImageNamed:@"puzzlepiece.extension"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [UISwitch new]; NSString *package = meta[@"package"];
        sw.on = deb_enabled(package, apps_selected_bundle_id());
        [sw addAction:[UIAction actionWithHandler:^(UIAction *a) {
            deb_set_enabled(package, apps_selected_bundle_id(), ((UISwitch *)a.sender).on); }]
            forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
    } else {
        if (!_shown.count) { cell.textLabel.text = @"无应用"; cell.selectionStyle = UITableViewCellSelectionStyleNone; return cell; }
        NSDictionary *app = _shown[ip.row];
        cell.textLabel.text = app[@"name"]; cell.detailTextLabel.text = app[@"bundleID"];
        cell.imageView.image = app_icon(app[@"bundleID"]) ?: [UIImage systemImageNamed:@"app"];
        BOOL selected = [app[@"bundleID"] isEqualToString:apps_selected_bundle_id()];
        cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    }
    return cell;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 2 || !_shown.count) return;
    NSDictionary *app = _shown[ip.row];
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if ([app[@"bundleID"] isEqualToString:apps_selected_bundle_id()]) {
        // 再点一次已选中的应用：切回桌面 SpringBoard
        [d removeObjectForKey:kTargetBundle]; [d removeObjectForKey:kTargetProcess]; [d removeObjectForKey:kTargetName];
        alog(@"[APP] 注入目标已切回桌面 SpringBoard");
    } else {
        [d setObject:app[@"bundleID"] forKey:kTargetBundle];
        [d setObject:app[@"process"] forKey:kTargetProcess];
        [d setObject:app[@"name"] forKey:kTargetName];
        alog([NSString stringWithFormat:@"[APP] 注入目标：%@（%@，进程 %@）", app[@"name"], app[@"bundleID"], app[@"process"]]);
    }
    _debs = deb_plugins(); [tv reloadData];
}
- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 1 && _debs.count > 0; }
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 1 || !_debs.count) return nil;
    NSDictionary *meta = _debs[ip.row];
    __weak typeof(self) me = self;
    UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"移除"
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"移除插件"
                message:[NSString stringWithFormat:@"确定移除「%@」吗？它的文件和开关记录都会删掉。", meta[@"name"]]
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(NO); }]];
            [alert addAction:[UIAlertAction actionWithTitle:@"移除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
                deb_remove(meta[@"package"]); __strong typeof(me) strongMe = me; if (strongMe) { strongMe->_debs = deb_plugins(); [strongMe.tableView reloadData]; } done(YES); }]];
            [me presentViewController:alert animated:YES completion:nil];
        }];
    return [UISwipeActionsConfiguration configurationWithActions:@[remove]];
}
- (void)addManualApp {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"手动添加应用"
        message:@"填目标 App 的 Bundle ID 和进程名（进程名一般是 App 英文名，不填则用 Bundle ID 最后一段猜）。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"Bundle ID，如 com.tencent.xin"; tf.autocapitalizationType = UITextAutocapitalizationTypeNone; }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"进程名，如 WeChat（可不填）"; tf.autocapitalizationType = UITextAutocapitalizationTypeNone; }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"显示名称（可不填）"; }];
    __weak typeof(self) me = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"添加" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *bid = [alert.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!bid.length) return;
        NSString *proc = [alert.textFields[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!proc.length) proc = bid.lastPathComponent;
        NSString *name = [alert.textFields[2].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!name.length) name = proc;
        NSMutableArray *list = [[NSUserDefaults.standardUserDefaults arrayForKey:kManualApps] mutableCopy] ?: [NSMutableArray array];
        for (NSInteger i = (NSInteger)list.count - 1; i >= 0; i--)
            if ([list[i][@"bundleID"] isEqualToString:bid]) [list removeObjectAtIndex:(NSUInteger)i];
        [list addObject:@{ @"name": name, @"bundleID": bid, @"process": proc }];
        [NSUserDefaults.standardUserDefaults setObject:list forKey:kManualApps];
        __strong typeof(me) strongMe = me;
        if (strongMe) { strongMe->_apps = installed_apps(); strongMe->_shown = strongMe->_apps; [strongMe.tableView reloadData]; }
        alog([NSString stringWithFormat:@"[APP] 已手动添加 %@（%@，进程 %@），点它设为注入目标", name, bid, proc]);
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)importDeb {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
    picker.delegate = self; picker.allowsMultipleSelection = YES;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSMutableArray *errors = [NSMutableArray array];
    for (NSURL *url in urls) {
        if (![url.pathExtension.lowercaseString isEqualToString:@"deb"]) {
            [errors addObject:[NSString stringWithFormat:@"%@：不是 .deb 文件", url.lastPathComponent]]; continue; }
        NSString *err = deb_import(url);
        if (err) [errors addObject:[NSString stringWithFormat:@"%@：%@", url.lastPathComponent, err]];
    }
    _debs = deb_plugins(); [self.tableView reloadData];
    if (errors.count) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"导入失败"
            message:[errors componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}
@end
