#import "AxsDialMateRecordingsViewController.h"
#import "AxsDialMateRecordStore.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreFoundation/CoreFoundation.h>

@interface AxsDialMateRecordingsViewController () <UITableViewDataSource, UITableViewDelegate, AVAudioPlayerDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) NSMutableArray<AxsDialMateRecordingItem *> *items;

// Playback bar
@property (nonatomic, strong) UIView *playerBar;
@property (nonatomic, strong) UILabel *playerTitleLabel;
@property (nonatomic, strong) UILabel *playerTimeLabel;
@property (nonatomic, strong) UISlider *progressSlider;
@property (nonatomic, strong) UIButton *playPauseButton;
@property (nonatomic, strong) UIButton *speakerButton;
@property (nonatomic, strong) UIButton *shareButton;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) NSLayoutConstraint *playerBarHeightConstraint;
@property (nonatomic) NSInteger lastPlayButtonState;
@property (nonatomic) NSInteger lastSpeakerButtonState;

// Multi-select deletion bar
@property (nonatomic, strong) UIView *batchBar;
@property (nonatomic, strong) UIButton *selectAllButton;
@property (nonatomic, strong) UIButton *deleteSelectedButton;
@property (nonatomic, strong) NSLayoutConstraint *batchBarHeightConstraint;

// Audio playback state
@property (nonatomic, strong, nullable) AVAudioPlayer *player;
@property (nonatomic, strong, nullable) AxsDialMateRecordingItem *playingItem;
@property (nonatomic, strong, nullable) NSTimer *progressTimer;
@property (nonatomic) BOOL isScrubbing;
@property (nonatomic) BOOL useSpeaker;
@end

static void axs_dialmate_recordingsListChanged(CFNotificationCenterRef center, void *observer,
                                               CFStringRef name, const void *object, CFDictionaryRef info) {
    (void)center; (void)name; (void)object; (void)info;
    AxsDialMateRecordingsViewController *vc = (__bridge AxsDialMateRecordingsViewController *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [vc performSelector:@selector(axs_dialmate_reloadRecordings)];
    });
}

static UIImage *axs_dialmate_symbolImage(NSString *name, CGFloat pointSize, UIImageSymbolWeight weight, UIColor *tintColor) {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:weight];
    UIImage *img = [UIImage systemImageNamed:name withConfiguration:cfg];
    if (!img) return nil;
    if (tintColor) {
        return [img imageWithTintColor:tintColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    }
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

@implementation AxsDialMateRecordingsViewController

- (instancetype)init {
    self = [super init];
    if (self) {
        self.title = @"通话录音";
        _items = [NSMutableArray array];
        _useSpeaker = YES;
        _lastPlayButtonState = -1;
        _lastSpeakerButtonState = -1;
    }
    return self;
}

- (void)dealloc {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            (__bridge const void *)self);
    [self axs_dialmate_stopPlayback];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.title = @"通话录音";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAutomatic;

    [self axs_dialmate_setupNavigationItems];
    [self axs_dialmate_setupTableView];
    [self axs_dialmate_setupPlayerBar];
    [self axs_dialmate_setupBatchBar];
    [self axs_dialmate_setupLayout];
    if ([self respondsToSelector:@selector(setContentScrollView:forEdge:)]) {
        [self setContentScrollView:self.tableView forEdge:NSDirectionalRectEdgeAll];
    }

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge const void *)self,
                                    axs_dialmate_recordingsListChanged,
                                    (__bridge CFStringRef)AxsDialMateRecordListChangedNotify,
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);

    [self axs_dialmate_reloadRecordings];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self axs_dialmate_syncNavigationItems];
    [self axs_dialmate_reloadRecordings];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.isMovingFromParentViewController) {
        [self axs_dialmate_stopPlayback];
    }
}

#pragma mark - UI Setup

- (UINavigationItem *)axs_dialmate_effectiveNavigationItem {
    return self.axs_dialmate_hostNavigationItem ?: self.navigationItem;
}

- (void)axs_dialmate_syncNavigationItems {
    UIBarButtonItem *editBtn = [[UIBarButtonItem alloc] initWithTitle:(self.tableView.isEditing ? @"完成" : @"选择")
                                                                style:UIBarButtonItemStylePlain
                                                               target:self
                                                               action:@selector(axs_dialmate_toggleEditMode:)];
    editBtn.enabled = (self.items.count > 0 || self.tableView.isEditing);
    [self axs_dialmate_effectiveNavigationItem].rightBarButtonItem = editBtn;
    [self axs_dialmate_effectiveNavigationItem].title = @"通话录音";
}

- (void)axs_dialmate_setupNavigationItems {
    [self axs_dialmate_syncNavigationItems];
}

- (void)axs_dialmate_setupTableView {
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.allowsMultipleSelectionDuringEditing = YES;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 68.0;

    UIRefreshControl *refresh = [[UIRefreshControl alloc] init];
    [refresh addTarget:self action:@selector(axs_dialmate_handleRefresh:) forControlEvents:UIControlEventValueChanged];
    self.tableView.refreshControl = refresh;

    self.emptyLabel = [[UILabel alloc] init];
    self.emptyLabel.numberOfLines = 0;
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.font = [UIFont systemFontOfSize:14.0];
    self.emptyLabel.textColor = [UIColor secondaryLabelColor];
    self.emptyLabel.text = @"暂无通话录音文件\n\n录音目录：\n/var/mobile/Media/Recordings/DialMate/";
    self.tableView.backgroundView = self.emptyLabel;

    [self.view addSubview:self.tableView];
}

- (void)axs_dialmate_setupPlayerBar {
    self.playerBar = [[UIView alloc] init];
    self.playerBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.playerBar.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.playerBar.clipsToBounds = YES;

    UIView *sep = [[UIView alloc] init];
    sep.translatesAutoresizingMaskIntoConstraints = NO;
    sep.backgroundColor = [UIColor separatorColor];
    [self.playerBar addSubview:sep];

    self.playerTitleLabel = [[UILabel alloc] init];
    self.playerTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.playerTitleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    self.playerTitleLabel.textColor = [UIColor labelColor];
    self.playerTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.playerBar addSubview:self.playerTitleLabel];

    self.playerTimeLabel = [[UILabel alloc] init];
    self.playerTimeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.playerTimeLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightRegular];
    self.playerTimeLabel.textColor = [UIColor secondaryLabelColor];
    self.playerTimeLabel.textAlignment = NSTextAlignmentRight;
    self.playerTimeLabel.text = @"00:00 / 00:00";
    [self.playerBar addSubview:self.playerTimeLabel];

    self.progressSlider = [[UISlider alloc] init];
    self.progressSlider.translatesAutoresizingMaskIntoConstraints = NO;
    self.progressSlider.minimumValue = 0.0f;
    self.progressSlider.maximumValue = 1.0f;
    [self.progressSlider addTarget:self action:@selector(axs_dialmate_sliderTouchDown:) forControlEvents:UIControlEventTouchDown];
    [self.progressSlider addTarget:self action:@selector(axs_dialmate_sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self.progressSlider addTarget:self action:@selector(axs_dialmate_sliderTouchUp:)
                  forControlEvents:(UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel)];
    [self.playerBar addSubview:self.progressSlider];

    self.speakerButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.speakerButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.speakerButton.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    self.speakerButton.tintColor = [UIColor secondaryLabelColor];
    [self.speakerButton addTarget:self action:@selector(axs_dialmate_toggleSpeaker:) forControlEvents:UIControlEventTouchUpInside];
    [self.playerBar addSubview:self.speakerButton];

    self.playPauseButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.playPauseButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.playPauseButton.tintColor = [UIColor systemBlueColor];
    [self.playPauseButton setImage:axs_dialmate_symbolImage(@"play.circle.fill", 34.0, UIImageSymbolWeightMedium, nil)
                          forState:UIControlStateNormal];
    [self.playPauseButton addTarget:self action:@selector(axs_dialmate_togglePlayPause:) forControlEvents:UIControlEventTouchUpInside];
    [self.playerBar addSubview:self.playPauseButton];

    self.shareButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.shareButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.shareButton setImage:axs_dialmate_symbolImage(@"square.and.arrow.up", 19.0, UIImageSymbolWeightMedium, nil)
                      forState:UIControlStateNormal];
    [self.shareButton addTarget:self action:@selector(axs_dialmate_sharePlayingItem:) forControlEvents:UIControlEventTouchUpInside];
    [self.playerBar addSubview:self.shareButton];

    self.closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.closeButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.closeButton.tintColor = [UIColor tertiaryLabelColor];
    [self.closeButton setImage:axs_dialmate_symbolImage(@"xmark.circle.fill", 20.0, UIImageSymbolWeightRegular, nil)
                      forState:UIControlStateNormal];
    [self.closeButton addTarget:self action:@selector(axs_dialmate_closePlayerBar:) forControlEvents:UIControlEventTouchUpInside];
    [self.playerBar addSubview:self.closeButton];

    [NSLayoutConstraint activateConstraints:@[
        [sep.topAnchor constraintEqualToAnchor:self.playerBar.topAnchor],
        [sep.leadingAnchor constraintEqualToAnchor:self.playerBar.leadingAnchor],
        [sep.trailingAnchor constraintEqualToAnchor:self.playerBar.trailingAnchor],
        [sep.heightAnchor constraintEqualToConstant:0.5],

        [self.playerTitleLabel.topAnchor constraintEqualToAnchor:self.playerBar.topAnchor constant:10.0],
        [self.playerTitleLabel.leadingAnchor constraintEqualToAnchor:self.playerBar.leadingAnchor constant:16.0],
        [self.playerTitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.playerTimeLabel.leadingAnchor constant:-8.0],

        [self.playerTimeLabel.centerYAnchor constraintEqualToAnchor:self.playerTitleLabel.centerYAnchor],
        [self.playerTimeLabel.trailingAnchor constraintEqualToAnchor:self.playerBar.trailingAnchor constant:-16.0],
        [self.playerTimeLabel.widthAnchor constraintGreaterThanOrEqualToConstant:88.0],

        [self.progressSlider.topAnchor constraintEqualToAnchor:self.playerTitleLabel.bottomAnchor constant:4.0],
        [self.progressSlider.leadingAnchor constraintEqualToAnchor:self.playerBar.leadingAnchor constant:16.0],
        [self.progressSlider.trailingAnchor constraintEqualToAnchor:self.playerBar.trailingAnchor constant:-16.0],

        [self.playPauseButton.topAnchor constraintEqualToAnchor:self.progressSlider.bottomAnchor constant:2.0],
        [self.playPauseButton.centerXAnchor constraintEqualToAnchor:self.playerBar.centerXAnchor],
        [self.playPauseButton.widthAnchor constraintEqualToConstant:48.0],
        [self.playPauseButton.heightAnchor constraintEqualToConstant:44.0],

        [self.speakerButton.centerYAnchor constraintEqualToAnchor:self.playPauseButton.centerYAnchor],
        [self.speakerButton.leadingAnchor constraintEqualToAnchor:self.playerBar.leadingAnchor constant:16.0],
        [self.speakerButton.heightAnchor constraintEqualToConstant:36.0],

        [self.closeButton.centerYAnchor constraintEqualToAnchor:self.playPauseButton.centerYAnchor],
        [self.closeButton.trailingAnchor constraintEqualToAnchor:self.playerBar.trailingAnchor constant:-14.0],
        [self.closeButton.widthAnchor constraintEqualToConstant:36.0],
        [self.closeButton.heightAnchor constraintEqualToConstant:36.0],

        [self.shareButton.centerYAnchor constraintEqualToAnchor:self.playPauseButton.centerYAnchor],
        [self.shareButton.trailingAnchor constraintEqualToAnchor:self.closeButton.leadingAnchor constant:-6.0],
        [self.shareButton.widthAnchor constraintEqualToConstant:38.0],
        [self.shareButton.heightAnchor constraintEqualToConstant:36.0],
    ]];

    [self.view addSubview:self.playerBar];
}

- (void)axs_dialmate_setupBatchBar {
    self.batchBar = [[UIView alloc] init];
    self.batchBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.batchBar.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.batchBar.clipsToBounds = YES;

    UIView *sep = [[UIView alloc] init];
    sep.translatesAutoresizingMaskIntoConstraints = NO;
    sep.backgroundColor = [UIColor separatorColor];
    [self.batchBar addSubview:sep];

    self.selectAllButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.selectAllButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.selectAllButton setTitle:@"全选" forState:UIControlStateNormal];
    self.selectAllButton.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    [self.selectAllButton addTarget:self action:@selector(axs_dialmate_selectAll:) forControlEvents:UIControlEventTouchUpInside];
    [self.batchBar addSubview:self.selectAllButton];

    self.deleteSelectedButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.deleteSelectedButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.deleteSelectedButton setTitle:@"删除所选" forState:UIControlStateNormal];
    [self.deleteSelectedButton setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    [self.deleteSelectedButton setTitleColor:[UIColor tertiaryLabelColor] forState:UIControlStateDisabled];
    self.deleteSelectedButton.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    self.deleteSelectedButton.enabled = NO;
    [self.deleteSelectedButton addTarget:self action:@selector(axs_dialmate_deleteSelected:) forControlEvents:UIControlEventTouchUpInside];
    [self.batchBar addSubview:self.deleteSelectedButton];

    [NSLayoutConstraint activateConstraints:@[
        [sep.topAnchor constraintEqualToAnchor:self.batchBar.topAnchor],
        [sep.leadingAnchor constraintEqualToAnchor:self.batchBar.leadingAnchor],
        [sep.trailingAnchor constraintEqualToAnchor:self.batchBar.trailingAnchor],
        [sep.heightAnchor constraintEqualToConstant:0.5],

        [self.selectAllButton.leadingAnchor constraintEqualToAnchor:self.batchBar.leadingAnchor constant:20.0],
        [self.selectAllButton.topAnchor constraintEqualToAnchor:self.batchBar.topAnchor constant:8.0],
        [self.selectAllButton.heightAnchor constraintEqualToConstant:36.0],

        [self.deleteSelectedButton.trailingAnchor constraintEqualToAnchor:self.batchBar.trailingAnchor constant:-20.0],
        [self.deleteSelectedButton.centerYAnchor constraintEqualToAnchor:self.selectAllButton.centerYAnchor],
        [self.deleteSelectedButton.heightAnchor constraintEqualToConstant:36.0],
    ]];

    [self.view addSubview:self.batchBar];
}

- (void)axs_dialmate_setupLayout {
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.playerBarHeightConstraint = [self.playerBar.heightAnchor constraintEqualToConstant:0.0];
    self.batchBarHeightConstraint = [self.batchBar.heightAnchor constraintEqualToConstant:0.0];
    self.playerBar.hidden = YES;
    self.batchBar.hidden = YES;

    // Keep tableView full-bleed so UINavigationBar & UITabBar scroll-edge blur/large-title tracking works natively.
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [self.playerBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.playerBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.playerBar.bottomAnchor constraintEqualToAnchor:self.batchBar.topAnchor],
        self.playerBarHeightConstraint,

        [self.batchBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.batchBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.batchBar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        self.batchBarHeightConstraint,
    ]];
}

- (void)axs_dialmate_updateBottomOverlayInsets {
    CGFloat bottomExtra = self.playerBarHeightConstraint.constant + self.batchBarHeightConstraint.constant;
    UIEdgeInsets inset = self.tableView.contentInset;
    inset.bottom = bottomExtra;
    self.tableView.contentInset = inset;
    UIEdgeInsets indicator = self.tableView.verticalScrollIndicatorInsets;
    indicator.bottom = bottomExtra;
    self.tableView.verticalScrollIndicatorInsets = indicator;
    self.playerBar.hidden = (self.playerBarHeightConstraint.constant <= 0.1);
    self.batchBar.hidden = (self.batchBarHeightConstraint.constant <= 0.1);
}

#pragma mark - Data & Edit Mode

- (void)axs_dialmate_reloadRecordings {
    NSArray<AxsDialMateRecordingItem *> *loaded = axs_dialmate_loadRecordingItems();
    [self.items setArray:loaded];
    self.emptyLabel.hidden = (self.items.count > 0);
    [self axs_dialmate_effectiveNavigationItem].rightBarButtonItem.enabled = (self.items.count > 0 || self.tableView.isEditing);
    [self.tableView reloadData];
    [self axs_dialmate_updateBatchControls];
}

- (void)axs_dialmate_handleRefresh:(UIRefreshControl *)control {
    [self axs_dialmate_reloadRecordings];
    [control endRefreshing];
}

- (void)axs_dialmate_toggleEditMode:(id)sender {
    BOOL editing = !self.tableView.isEditing;
    if (editing) {
        [self axs_dialmate_stopPlayback];
    }
    [self.tableView setEditing:editing animated:YES];
    [self axs_dialmate_effectiveNavigationItem].rightBarButtonItem.title = editing ? @"完成" : @"选择";
    self.batchBarHeightConstraint.constant = editing ? 52.0 : 0.0;
    if (editing) self.batchBar.hidden = NO;
    [UIView animateWithDuration:0.22 animations:^{
        [self.view layoutIfNeeded];
        [self axs_dialmate_updateBottomOverlayInsets];
    }];
    [self axs_dialmate_updateBatchControls];
}

- (void)axs_dialmate_updateBatchControls {
    NSUInteger selCount = self.tableView.indexPathsForSelectedRows.count;
    self.deleteSelectedButton.enabled = (selCount > 0);
    NSString *delTitle = selCount > 0
        ? [NSString stringWithFormat:@"删除所选 (%lu)", (unsigned long)selCount]
        : @"删除所选";
    [self.deleteSelectedButton setTitle:delTitle forState:UIControlStateNormal];
    BOOL allSelected = (self.items.count > 0 && selCount == self.items.count);
    [self.selectAllButton setTitle:(allSelected ? @"取消全选" : @"全选") forState:UIControlStateNormal];
}

- (void)axs_dialmate_selectAll:(id)sender {
    BOOL allSelected = (self.items.count > 0 && self.tableView.indexPathsForSelectedRows.count == self.items.count);
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        NSIndexPath *ip = [NSIndexPath indexPathForRow:i inSection:0];
        if (allSelected) {
            [self.tableView deselectRowAtIndexPath:ip animated:NO];
        } else {
            [self.tableView selectRowAtIndexPath:ip animated:NO scrollPosition:UITableViewScrollPositionNone];
        }
    }
    [self axs_dialmate_updateBatchControls];
}

- (void)axs_dialmate_deleteSelected:(id)sender {
    NSArray<NSIndexPath *> *selected = self.tableView.indexPathsForSelectedRows;
    if (!selected.count) return;

    NSMutableArray<AxsDialMateRecordingItem *> *toDelete = [NSMutableArray arrayWithCapacity:selected.count];
    for (NSIndexPath *ip in selected) {
        if (ip.row >= 0 && (NSUInteger)ip.row < self.items.count) {
            [toDelete addObject:self.items[ip.row]];
        }
    }
    if (!toDelete.count) return;

    NSString *msg = [NSString stringWithFormat:@"确定删除选中的 %lu 条通话录音文件吗？删除后无法恢复。",
                     (unsigned long)toDelete.count];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"删除录音"
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __weak AxsDialMateRecordingsViewController *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSError *err = nil;
        axs_dialmate_deleteRecordingItems(toDelete, axs_dialmate_recordingsDirectory(), &err);
        [weakSelf axs_dialmate_reloadRecordings];
        if (weakSelf.items.count == 0 && weakSelf.tableView.isEditing) {
            [weakSelf axs_dialmate_toggleEditMode:nil];
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Audio Playback

- (void)axs_dialmate_configureAudioSession {
    AVAudioSession *session = [AVAudioSession sharedInstance];
    AVAudioSessionCategoryOptions opts = self.useSpeaker ? AVAudioSessionCategoryOptionDefaultToSpeaker : 0;
    [session setCategory:AVAudioSessionCategoryPlayAndRecord withOptions:opts error:nil];
    if (self.useSpeaker) {
        [session setCategory:AVAudioSessionCategoryPlayback error:nil];
        [session overrideOutputAudioPort:AVAudioSessionPortOverrideSpeaker error:nil];
    } else {
        [session setCategory:AVAudioSessionCategoryPlayAndRecord error:nil];
        [session overrideOutputAudioPort:AVAudioSessionPortOverrideNone error:nil];
    }
    [session setActive:YES error:nil];
}

- (void)axs_dialmate_syncPlaybackTimer:(BOOL)isPlaying {
    if (!isPlaying) {
        [self.progressTimer invalidate];
        self.progressTimer = nil;
        return;
    }
    if (self.progressTimer) return;

    __weak AxsDialMateRecordingsViewController *weakSelf = self;
    self.progressTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
        [weakSelf axs_dialmate_updatePlaybackUI];
    }];
}

- (void)axs_dialmate_playItem:(AxsDialMateRecordingItem *)item {
    if (!item || !item.filePath.length) return;
    if ([self.playingItem.fileName isEqualToString:item.fileName] && self.player) {
        [self axs_dialmate_togglePlayPause:nil];
        return;
    }

    [self axs_dialmate_stopPlayback];
    [self axs_dialmate_configureAudioSession];

    NSURL *url = [NSURL fileURLWithPath:item.filePath];
    NSError *err = nil;
    AVAudioPlayer *player = [[AVAudioPlayer alloc] initWithContentsOfURL:url error:&err];
    if (!player) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法播放录音"
            message:(err.localizedDescription ?: @"音频文件可能已损坏或不存在。")
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    player.delegate = self;
    [player prepareToPlay];
    [player play];

    self.player = player;
    self.playingItem = item;
    self.playerTitleLabel.text = [item axs_dialmate_displayTitle];
    self.progressSlider.maximumValue = (float)fmax(0.1, player.duration);
    self.progressSlider.value = 0.0f;
    [self axs_dialmate_updatePlaybackUI];

    self.playerBarHeightConstraint.constant = 116.0;
    self.playerBar.hidden = NO;
    [UIView animateWithDuration:0.22 animations:^{
        [self.view layoutIfNeeded];
        [self axs_dialmate_updateBottomOverlayInsets];
    }];

    [self.tableView reloadData];
}

- (void)axs_dialmate_stopPlayback {
    [self axs_dialmate_syncPlaybackTimer:NO];
    if (self.player) {
        [self.player stop];
        self.player.delegate = nil;
        self.player = nil;
    }
    self.playingItem = nil;
    self.lastPlayButtonState = -1;
    self.playerBarHeightConstraint.constant = 0.0;
    if (self.isViewLoaded) {
        [self.view layoutIfNeeded];
        [self axs_dialmate_updateBottomOverlayInsets];
        [self.tableView reloadData];
    }
}

- (NSString *)axs_dialmate_mmss:(NSTimeInterval)seconds {
    NSInteger s = (NSInteger)llround(fmax(0.0, seconds));
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)(s / 60), (long)(s % 60)];
}

- (void)axs_dialmate_closePlayerBar:(id)sender {
    (void)sender;
    [self axs_dialmate_stopPlayback];
}

- (void)axs_dialmate_updatePlaybackUI {
    NSInteger playingState = self.player.isPlaying ? 1 : 0;
    [self axs_dialmate_syncPlaybackTimer:(playingState == 1)];
    if (!self.player) return;
    if (!self.isScrubbing) {
        self.progressSlider.value = (float)self.player.currentTime;
    }
    self.playerTimeLabel.text = [NSString stringWithFormat:@"%@ / %@",
                                 [self axs_dialmate_mmss:self.player.currentTime],
                                 [self axs_dialmate_mmss:self.player.duration]];
    if (self.lastPlayButtonState != playingState) {
        self.lastPlayButtonState = playingState;
        NSString *symName = playingState ? @"pause.circle.fill" : @"play.circle.fill";
        [self.playPauseButton setImage:axs_dialmate_symbolImage(symName, 34.0, UIImageSymbolWeightMedium, nil)
                              forState:UIControlStateNormal];
        self.playPauseButton.accessibilityLabel = playingState ? @"暂停" : @"播放";
    }
    NSInteger speakerState = self.useSpeaker ? 1 : 0;
    if (self.lastSpeakerButtonState != speakerState) {
        self.lastSpeakerButtonState = speakerState;
        NSString *spkSym = speakerState ? @"speaker.wave.2.fill" : @"phone.fill";
        [self.speakerButton setImage:axs_dialmate_symbolImage(spkSym, 15.0, UIImageSymbolWeightMedium, nil)
                            forState:UIControlStateNormal];
        [self.speakerButton setTitle:(speakerState ? @" 扬声器" : @" 听筒") forState:UIControlStateNormal];
        self.speakerButton.tintColor = speakerState ? [UIColor systemBlueColor] : [UIColor secondaryLabelColor];
    }
}

- (void)axs_dialmate_togglePlayPause:(id)sender {
    if (!self.player) return;
    if (self.player.isPlaying) {
        [self.player pause];
    } else {
        [self axs_dialmate_configureAudioSession];
        [self.player play];
    }
    [self axs_dialmate_updatePlaybackUI];
    [self.tableView reloadData];
}

- (void)axs_dialmate_toggleSpeaker:(id)sender {
    self.useSpeaker = !self.useSpeaker;
    [self axs_dialmate_configureAudioSession];
    [self axs_dialmate_updatePlaybackUI];
}

- (void)axs_dialmate_sharePlayingItem:(id)sender {
    if (!self.playingItem.filePath.length) return;
    NSURL *url = [NSURL fileURLWithPath:self.playingItem.filePath];
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[url]
                                                                     applicationActivities:nil];
    if (vc.popoverPresentationController) {
        vc.popoverPresentationController.sourceView = self.shareButton;
        vc.popoverPresentationController.sourceRect = self.shareButton.bounds;
    }
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)axs_dialmate_sliderTouchDown:(UISlider *)slider {
    self.isScrubbing = YES;
}

- (void)axs_dialmate_sliderChanged:(UISlider *)slider {
    if (!self.player) return;
    self.playerTimeLabel.text = [NSString stringWithFormat:@"%@ / %@",
                                 [self axs_dialmate_mmss:slider.value],
                                 [self axs_dialmate_mmss:self.player.duration]];
}

- (void)axs_dialmate_sliderTouchUp:(UISlider *)slider {
    self.isScrubbing = NO;
    if (self.player) {
        self.player.currentTime = slider.value;
    }
    [self axs_dialmate_updatePlaybackUI];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    (void)flag;
    if (player != self.player) return;
    [self axs_dialmate_updatePlaybackUI];
    [self.tableView reloadData];
}

#pragma mark - UITableViewDataSource & Delegate

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.items.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellID = @"AxsDialMateRecordingCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellID];
        cell.textLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightMedium];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.5];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.numberOfLines = 2;
    }

    AxsDialMateRecordingItem *item = self.items[indexPath.row];
    BOOL isCurrent = [self.playingItem.fileName isEqualToString:item.fileName];
    BOOL isPlayingNow = isCurrent && self.player.isPlaying;
    cell.textLabel.text = [item axs_dialmate_displayTitle];
    cell.textLabel.textColor = isCurrent ? [UIColor systemBlueColor] : [UIColor labelColor];

    if (isPlayingNow) {
        cell.imageView.image = axs_dialmate_symbolImage(@"pause.circle.fill", 24.0, UIImageSymbolWeightMedium, [UIColor systemBlueColor]);
    } else if (isCurrent) {
        cell.imageView.image = axs_dialmate_symbolImage(@"play.circle.fill", 24.0, UIImageSymbolWeightMedium, [UIColor systemOrangeColor]);
    } else {
        cell.imageView.image = axs_dialmate_symbolImage(@"play.circle", 24.0, UIImageSymbolWeightRegular, [UIColor secondaryLabelColor]);
    }

    NSMutableArray<NSString *> *metaParts = [NSMutableArray array];
    [metaParts addObject:[item axs_dialmate_directionBadge]];
    if (item.callSource.length) [metaParts addObject:item.callSource];
    if (item.formatLabel.length) [metaParts addObject:item.formatLabel];
    if (item.duration > 0.1) [metaParts addObject:[item axs_dialmate_formattedDuration]];
    [metaParts addObject:[item axs_dialmate_formattedFileSize]];

    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@",
                                 [item axs_dialmate_formattedDate],
                                 [metaParts componentsJoinedByString:@" · "]];
    cell.accessoryType = UITableViewCellAccessoryNone;
    if (isPlayingNow) {
        UIImageView *wave = [[UIImageView alloc] initWithImage:
            axs_dialmate_symbolImage(@"waveform", 17.0, UIImageSymbolWeightMedium, [UIColor systemBlueColor])];
        wave.contentMode = UIViewContentModeScaleAspectFit;
        [wave sizeToFit];
        cell.accessoryView = wave;
    } else {
        cell.accessoryView = nil;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView.isEditing) {
        [self axs_dialmate_updateBatchControls];
        return;
    }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= 0 && (NSUInteger)indexPath.row < self.items.count) {
        [self axs_dialmate_playItem:self.items[indexPath.row]];
    }
}

- (void)tableView:(UITableView *)tableView didDeselectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView.isEditing) {
        [self axs_dialmate_updateBatchControls];
    }
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)tableView:(UITableView *)tableView
commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
 forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    if (indexPath.row < 0 || (NSUInteger)indexPath.row >= self.items.count) return;
    AxsDialMateRecordingItem *item = self.items[indexPath.row];
    if ([self.playingItem.fileName isEqualToString:item.fileName]) {
        [self axs_dialmate_stopPlayback];
    }
    axs_dialmate_deleteRecordingItems(@[item], axs_dialmate_recordingsDirectory(), nil);
    [self axs_dialmate_reloadRecordings];
}

@end
