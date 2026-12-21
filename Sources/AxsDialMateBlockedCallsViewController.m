#import "AxsDialMateBlockedCallsViewController.h"
#import "AxsDialMateBlockedStore.h"
#import "AxsDialMateNumberSearch.h"
#import <CoreFoundation/CoreFoundation.h>

static void axs_dialmate_blockedListChangedCallback(CFNotificationCenterRef center, void *observer,
                                                    CFStringRef name, const void *object, CFDictionaryRef info) {
    (void)center; (void)name; (void)object; (void)info;
    AxsDialMateBlockedCallsViewController *vc = (__bridge AxsDialMateBlockedCallsViewController *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        axs_dialmate_invalidateBlockedCallCache();
        [vc axs_dialmate_reloadRecords];
    });
}

@interface AxsDialMateBlockedCallsViewController ()
@property (nonatomic, strong) NSMutableArray<AxsDialMateBlockedCallRecord *> *records;
@property (nonatomic, strong) UILabel *emptyLabel;
@end

@implementation AxsDialMateBlockedCallsViewController

- (instancetype)init {
    return [self initWithEmbeddedStyle:NO];
}

- (instancetype)initWithEmbeddedStyle:(BOOL)embedded {
    self = [super initWithStyle:(embedded ? UITableViewStylePlain : UITableViewStyleInsetGrouped)];
    if (self) {
        _axs_dialmate_embeddedInRecents = embedded;
        _records = [NSMutableArray array];
        self.title = @"拦截记录";
    }
    return self;
}

- (void)dealloc {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            (__bridge const void *)self);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"拦截记录";
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 68.0;
    if (self.axs_dialmate_embeddedInRecents) {
        self.tableView.backgroundColor = [UIColor systemBackgroundColor];
        self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    } else {
        self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
        self.navigationItem.rightBarButtonItem =
            [[UIBarButtonItem alloc] initWithTitle:@"清空"
                                             style:UIBarButtonItemStylePlain
                                            target:self
                                            action:@selector(axs_dialmate_confirmClearAll:)];
    }

    UIRefreshControl *refresh = [[UIRefreshControl alloc] init];
    [refresh addTarget:self action:@selector(axs_dialmate_handleRefresh:) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = refresh;

    self.emptyLabel = [[UILabel alloc] init];
    self.emptyLabel.numberOfLines = 0;
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.font = [UIFont systemFontOfSize:14.0];
    self.emptyLabel.textColor = [UIColor secondaryLabelColor];
    self.emptyLabel.text = @"暂无号码拦截记录\n\n开启「骚扰拦截」后，所有被自动拦截的来电\n都会在此显示号码、归属地与拦截原因。";
    self.tableView.backgroundView = self.emptyLabel;

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge const void *)self,
                                    axs_dialmate_blockedListChangedCallback,
                                    (__bridge CFStringRef)AxsDialMateBlockedListChangedNotify,
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);

    [self axs_dialmate_reloadRecords];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self axs_dialmate_reloadRecords];
}

- (void)axs_dialmate_reloadRecords {
    NSArray<AxsDialMateBlockedCallRecord *> *loaded = axs_dialmate_loadBlockedCallRecords();
    [self.records setArray:loaded];
    self.emptyLabel.hidden = (self.records.count > 0);
    if (!self.axs_dialmate_embeddedInRecents) {
        self.navigationItem.rightBarButtonItem.enabled = (self.records.count > 0);
    }
    [self.tableView reloadData];
}

- (void)axs_dialmate_handleRefresh:(UIRefreshControl *)control {
    [self axs_dialmate_reloadRecords];
    [control endRefreshing];
}

- (void)axs_dialmate_confirmClearAll:(id)sender {
    (void)sender;
    if (!self.records.count) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"清空拦截记录"
                                                                   message:@"确定要清空全部号码拦截记录吗？"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __weak AxsDialMateBlockedCallsViewController *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        (void)action;
        axs_dialmate_clearAllBlockedCallRecords();
        [weakSelf axs_dialmate_reloadRecords];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Table View

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return (NSInteger)self.records.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellID = @"AxsDialMateBlockedCallCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellID];
        cell.textLabel.font = [UIFont systemFontOfSize:16.5 weight:UIFontWeightMedium];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.5];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.numberOfLines = 2;
    }

    AxsDialMateBlockedCallRecord *rec = self.records[indexPath.row];
    cell.textLabel.text = [rec axs_dialmate_displayNumber];
    cell.textLabel.textColor = [UIColor systemRedColor];

    UIImageSymbolConfiguration *symCfg =
        [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightMedium];
    UIImage *icon = [UIImage systemImageNamed:@"hand.raised.slash.fill" withConfiguration:symCfg]
                 ?: [UIImage systemImageNamed:@"nosign" withConfiguration:symCfg];
    cell.imageView.image = [icon imageWithTintColor:[UIColor systemRedColor]
                                      renderingMode:UIImageRenderingModeAlwaysOriginal];

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [parts addObject:[rec axs_dialmate_badgeSummary]];
    if (rec.location.length) [parts addObject:rec.location];
    if (rec.guardSource.length) [parts addObject:rec.guardSource];

    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@",
                                 [parts componentsJoinedByString:@" · "],
                                 [rec axs_dialmate_formattedDate]];
    cell.accessoryType = UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row < 0 || (NSUInteger)indexPath.row >= self.records.count) return;
    AxsDialMateBlockedCallRecord *rec = self.records[indexPath.row];
    NSString *display = [rec axs_dialmate_displayNumber];
    NSString *dialable = axs_dialmate_normalizedNumber(rec.phoneNumber);

    NSMutableArray<NSString *> *meta = [NSMutableArray array];
    [meta addObject:[rec axs_dialmate_badgeSummary]];
    if (rec.location.length) [meta addObject:rec.location];
    [meta addObject:[rec axs_dialmate_formattedDate]];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:display
                                                                   message:[meta componentsJoinedByString:@"\n"]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak AxsDialMateBlockedCallsViewController *weakSelf = self;
    if (dialable.length) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"回拨此号码" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            (void)action;
            NSURL *url = [NSURL URLWithString:[@"tel://" stringByAppendingString:dialable]];
            if (url) {
                [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
            }
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"复制号码" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            (void)action;
            [UIPasteboard generalPasteboard].string = rec.phoneNumber;
        }]];
        if (self.axs_dialmate_addToWhitelistHandler) {
            [sheet addAction:[UIAlertAction actionWithTitle:@"加入白名单" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                (void)action;
                if (weakSelf.axs_dialmate_addToWhitelistHandler) {
                    weakSelf.axs_dialmate_addToWhitelistHandler(dialable);
                }
            }]];
        }
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"删除此记录" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        (void)action;
        axs_dialmate_deleteBlockedCallRecordWithID(rec.recordID);
        [weakSelf axs_dialmate_reloadRecords];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];

    UIPopoverPresentationController *pop = sheet.popoverPresentationController;
    if (pop) {
        UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
        pop.sourceView = cell ?: self.view;
        pop.sourceRect = cell ? cell.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)indexPath;
    return YES;
}

- (void)tableView:(UITableView *)tableView
commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
 forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    if (indexPath.row < 0 || (NSUInteger)indexPath.row >= self.records.count) return;
    AxsDialMateBlockedCallRecord *rec = self.records[indexPath.row];
    axs_dialmate_deleteBlockedCallRecordWithID(rec.recordID);
    [self axs_dialmate_reloadRecords];
}

@end
