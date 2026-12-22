#import "AxsDialMateRootListController.h"
#import "AxsDialMatePreferences.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static NSString * const AxsDialMateJBHideAppListPrefKey = @"jbHideAppList";

#pragma mark - App Info Model

@interface AxsDialMateJBHideAppItem : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@end

@implementation AxsDialMateJBHideAppItem
@end

#pragma mark - Private LSApplicationWorkspace Declarations

@interface NSObject (AxsDialMateLSPrivate)
+ (id)defaultWorkspace;
- (NSArray *)allInstalledApplications;
- (NSString *)applicationIdentifier;
- (NSString *)localizedName;
- (NSString *)applicationType;
@end

#pragma mark - Target App Picker Controller

@interface AxsDialMateJBHideAppListController : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, strong) NSArray<AxsDialMateJBHideAppItem *> *allApps;
@property (nonatomic, strong) NSArray<AxsDialMateJBHideAppItem *> *filteredApps;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedBundleIDs;
@property (nonatomic, strong) UISearchController *searchController;
@end

@implementation AxsDialMateJBHideAppListController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"选择目标应用";
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    NSDictionary *prefs = axs_dialmate_readPreferences();
    id saved = prefs[AxsDialMateJBHideAppListPrefKey];
    self.selectedBundleIDs = [NSMutableSet set];
    if ([saved isKindOfClass:[NSArray class]]) {
        for (id obj in (NSArray *)saved) {
            if ([obj isKindOfClass:[NSString class]] && ((NSString *)obj).length > 0) {
                [self.selectedBundleIDs addObject:obj];
            }
        }
    }

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"搜索应用名称或 Bundle ID";
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"清空"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(axs_dialmate_clearSelected)];
    [self axs_dialmate_loadInstalledApps];
}

- (void)axs_dialmate_loadInstalledApps {
    NSMutableArray<AxsDialMateJBHideAppItem *> *items = [NSMutableArray array];
    Class wsCls = objc_getClass("LSApplicationWorkspace");
    if (wsCls && [wsCls respondsToSelector:@selector(defaultWorkspace)]) {
        id ws = [wsCls defaultWorkspace];
        if (ws && [ws respondsToSelector:@selector(allInstalledApplications)]) {
            NSArray *apps = [ws allInstalledApplications];
            for (id proxy in apps) {
                if (![proxy respondsToSelector:@selector(applicationIdentifier)]) continue;
                NSString *bid = [proxy applicationIdentifier];
                if (![bid isKindOfClass:[NSString class]] || bid.length == 0) continue;
                if ([bid hasPrefix:@"com.apple."]) continue;
                NSString *appType = [proxy respondsToSelector:@selector(applicationType)]
                    ? [proxy applicationType]
                    : @"User";
                if ([appType isKindOfClass:[NSString class]] && [appType isEqualToString:@"System"]) {
                    continue;
                }
                AxsDialMateJBHideAppItem *item = [[AxsDialMateJBHideAppItem alloc] init];
                item.bundleID = bid;
                NSString *name = [proxy respondsToSelector:@selector(localizedName)]
                    ? [proxy localizedName]
                    : nil;
                item.displayName = ([name isKindOfClass:[NSString class]] && name.length > 0) ? name : bid;
                [items addObject:item];
            }
        }
    }
    [items sortUsingComparator:^NSComparisonResult(AxsDialMateJBHideAppItem *a, AxsDialMateJBHideAppItem *b) {
        BOOL aSel = [self.selectedBundleIDs containsObject:a.bundleID];
        BOOL bSel = [self.selectedBundleIDs containsObject:b.bundleID];
        if (aSel != bSel) return aSel ? NSOrderedAscending : NSOrderedDescending;
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];
    self.allApps = items;
    self.filteredApps = items;
    [self.tableView reloadData];
}

- (void)axs_dialmate_saveSelection {
    NSArray<NSString *> *sorted = [[self.selectedBundleIDs allObjects]
        sortedArrayUsingSelector:@selector(compare:)];
    NSError *error = nil;
    if (!axs_dialmate_writePreference(AxsDialMateJBHideAppListPrefKey, sorted, &error)) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"保存失败"
                                                                       message:(error.localizedDescription ?: @"无法写入配置文件")
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

- (void)axs_dialmate_clearSelected {
    [self.selectedBundleIDs removeAllObjects];
    [self axs_dialmate_saveSelection];
    [self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *query = [searchController.searchBar.text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (query.length == 0) {
        self.filteredApps = self.allApps;
    } else {
        NSMutableArray<AxsDialMateJBHideAppItem *> *matches = [NSMutableArray array];
        for (AxsDialMateJBHideAppItem *item in self.allApps) {
            if ([item.displayName localizedCaseInsensitiveContainsString:query] ||
                [item.bundleID localizedCaseInsensitiveContainsString:query]) {
                [matches addObject:item];
            }
        }
        self.filteredApps = matches;
    }
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.filteredApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString * const kCellID = @"AxsDialMateJBHideAppCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kCellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:kCellID];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
    }
    AxsDialMateJBHideAppItem *item = self.filteredApps[indexPath.row];
    cell.textLabel.text = item.displayName;
    cell.detailTextLabel.text = item.bundleID;
    BOOL selected = [self.selectedBundleIDs containsObject:item.bundleID];
    cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    AxsDialMateJBHideAppItem *item = self.filteredApps[indexPath.row];
    if ([self.selectedBundleIDs containsObject:item.bundleID]) {
        [self.selectedBundleIDs removeObject:item.bundleID];
    } else {
        [self.selectedBundleIDs addObject:item.bundleID];
    }
    [self axs_dialmate_saveSelection];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end

#pragma mark - JBHide Settings Page Controller

@interface AxsDialMateJBHideListController : AxsDialMateRootListController
@end

@implementation AxsDialMateJBHideListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"AxsDialMateJBHide"
                                                  target:self] mutableCopy];
    }
    return _specifiers;
}

- (void)axs_dialmate_openJBHideApps:(id)sender {
    (void)sender;
    AxsDialMateJBHideAppListController *vc = [[AxsDialMateJBHideAppListController alloc]
        initWithStyle:UITableViewStyleInsetGrouped];
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)axs_dialmate_showJBHideSummary:(id)sender {
    (void)sender;
    NSDictionary *prefs = axs_dialmate_readPreferences();
    BOOL globalOn = [prefs[@"enabled"] boolValue];
    BOOL jbOn = [prefs[@"jbHideEnabled"] boolValue];
    BOOL allUserApps = [prefs[@"jbHideBlockAllUserApps"] boolValue];
    BOOL noInject = prefs[@"jbHideDisableInjection"] ? [prefs[@"jbHideDisableInjection"] boolValue] : YES;
    BOOL blockScheme = prefs[@"jbHideBlockSchemes"] ? [prefs[@"jbHideBlockSchemes"] boolValue] : YES;
    BOOL filterPlugin = prefs[@"jbHideFilterPlugins"] ? [prefs[@"jbHideFilterPlugins"] boolValue] : YES;
    NSArray *apps = [prefs[AxsDialMateJBHideAppListPrefKey] isKindOfClass:[NSArray class]]
        ? prefs[AxsDialMateJBHideAppListPrefKey]
        : @[];

    NSMutableString *msg = [NSMutableString string];
    [msg appendFormat:@"插件总开关：%@\n", globalOn ? @"已开启" : @"已关闭"];
    [msg appendFormat:@"屏蔽越狱检测：%@\n", jbOn ? @"已开启" : @"已关闭"];
    BOOL icbc = prefs[@"jbHideICBCFixEnabled"] ? [prefs[@"jbHideICBCFixEnabled"] boolValue] : YES;
    BOOL psbc = prefs[@"jbHidePSBCFixEnabled"] ? [prefs[@"jbHidePSBCFixEnabled"] boolValue] : YES;
    [msg appendFormat:@"银行专用：工行 %@ | 邮储 %@（需要开启应用注入）\n", icbc ? @"开" : @"关", psbc ? @"开" : @"关"];
    [msg appendFormat:@"策略：禁注 %@ | Scheme %@ | 扩展 %@\n",
        noInject ? @"开" : @"关",
        blockScheme ? @"开" : @"关",
        filterPlugin ? @"开" : @"关"];
    [msg appendFormat:@"范围：%@\n", allUserApps ? @"全部第三方应用" : [NSString stringWithFormat:@"已选 %lu 个应用", (unsigned long)apps.count]];
    if (apps.count > 0 && !allUserApps) {
        [msg appendString:@"\n已选 Bundle ID：\n"];
        [msg appendString:[apps componentsJoinedByString:@"\n"]];
    }

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"屏蔽越狱检测状态"
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
