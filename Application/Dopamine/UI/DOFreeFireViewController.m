//
//  DOFreeFireViewController.m
//  Dopamine
//
//  Full-screen FreeFire function panel. Pushed from the FreeFire menu entry
//  after the bridge attaches. Tabbed like the reference projects' HUD: Status,
//  ESP, Aim — each tab is a section of toggle rows bound to DOFreeFireBridge.
//  Watches the FreeFire process and detaches + updates when it dies.
//

#import "DOFreeFireViewController.h"
#import "../Jailbreak/DOFreeFireBridge.h"
#import "../Jailbreak/DOJailbreaker.h"

typedef NS_ENUM(NSInteger, DOFreeFireTab) {
    DOFreeFireTabStatus = 0,
    DOFreeFireTabESP,
    DOFreeFireTabAim,
};

static NSString * const kCellID = @"DOFreeFireCell";
static NSString * const kHeaderID = @"DOFreeFireHeader";

@implementation DOFreeFireViewController
{
    UISegmentedControl *_tabs;
    UITableView *_table;
    NSTimer *_watchTimer;
    NSArray<NSString *> *_statusKeys;
    NSArray<NSString *> *_espKeys;
    NSArray<NSString *> *_aimKeys;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"FreeFire";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    _tabs = [[UISegmentedControl alloc] initWithItems:@[@"Status", @"ESP", @"Aim"]];
    _tabs.selectedSegmentIndex = DOFreeFireTabESP;
    _tabs.translatesAutoresizingMaskIntoConstraints = NO;
    [_tabs addTarget:self action:@selector(tabChanged:) forControlEvents:UIControlEventValueChanged];

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.translatesAutoresizingMaskIntoConstraints = NO;
    _table.dataSource = self;
    _table.delegate = self;
    _table.separatorInset = UIEdgeInsetsMake(0, 16, 0, 16);
    [_table registerClass:[UITableViewCell class] forCellReuseIdentifier:kCellID];
    [_table registerClass:[UITableViewHeaderFooterView class] forHeaderFooterViewReuseIdentifier:kHeaderID];

    [self.view addSubview:_tabs];
    [self.view addSubview:_table];

    [NSLayoutConstraint activateConstraints:@[
        [_tabs.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:8],
        [_tabs.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [_tabs.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [_table.topAnchor constraintEqualToAnchor:_tabs.bottomAnchor constant:8],
        [_table.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_table.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_table.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    _statusKeys = @[@"process", @"attach", @"base"];
    _espKeys = @[@"espEnabled", @"espShowBoxes", @"espShowLines", @"espShowHealth",
                 @"espShowNames", @"espShowDistance", @"espShowPlayerCount", @"espShowBones"];
    _aimKeys = @[@"aimEnabled", @"aimDrawFov", @"aimFovRadius"];

    [self startWatching];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
}

- (void)dealloc
{
    [_watchTimer invalidate];
}

#pragma mark - Process watching

- (void)startWatching
{
    __weak typeof(self) weakSelf = self;
    _watchTimer = [NSTimer timerWithTimeInterval:2.0
                                          target:weakSelf
                                        selector:@selector(watchTick)
                                        userInfo:nil
                                         repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_watchTimer forMode:NSRunLoopCommonModes];
}

- (void)watchTick
{
    DOFreeFireBridge *bridge = [DOFreeFireBridge sharedInstance];
    pid_t pid = [bridge findFreeFirePid];
    if (bridge.attached && pid <= 0) {
        DOKRWLog(@"ff: process died, detaching");
        [bridge detach];
    }
    [self refreshVisibleStatusCells];
}

- (void)refreshVisibleStatusCells
{
    if (_tabs.selectedSegmentIndex != DOFreeFireTabStatus) return;
    for (UITableViewCell *cell in [_table visibleCells]) {
        NSIndexPath *path = [_table indexPathForCell:cell];
        if (!path || path.row >= (NSInteger)_statusKeys.count) continue;
        cell.detailTextLabel.text = [self statusDetailForKey:_statusKeys[path.row]];
    }
}

#pragma mark - Actions

- (void)tabChanged:(UISegmentedControl *)sender
{
    [_table reloadData];
}

- (void)toggleChanged:(UISwitch *)sw
{
    DOFreeFireBridge *bridge = [DOFreeFireBridge sharedInstance];
    NSIndexPath *path = [_table indexPathForCell:(UITableViewCell *)sw.superview.superview];
    if (!path) return;

    NSString *key = [self keyForPath:path];
    if (!key || [key isEqualToString:@"aimFovRadius"]) return;

    BOOL on = sw.isOn;
    if ([key isEqualToString:@"espEnabled"]) bridge.espEnabled = on;
    else if ([key isEqualToString:@"espShowBoxes"]) bridge.espShowBoxes = on;
    else if ([key isEqualToString:@"espShowLines"]) bridge.espShowLines = on;
    else if ([key isEqualToString:@"espShowHealth"]) bridge.espShowHealth = on;
    else if ([key isEqualToString:@"espShowNames"]) bridge.espShowNames = on;
    else if ([key isEqualToString:@"espShowDistance"]) bridge.espShowDistance = on;
    else if ([key isEqualToString:@"espShowPlayerCount"]) bridge.espShowPlayerCount = on;
    else if ([key isEqualToString:@"espShowBones"]) bridge.espShowBones = on;
    else if ([key isEqualToString:@"aimEnabled"]) bridge.aimEnabled = on;
    else if ([key isEqualToString:@"aimDrawFov"]) bridge.aimDrawFov = on;

    DOKRWLog(@"ff: function %@ -> %@", key, on ? @"on" : @"off");
}

- (void)fovSliderChanged:(UISlider *)slider
{
    DOFreeFireBridge *bridge = [DOFreeFireBridge sharedInstance];
    bridge.aimFovRadius = slider.value;
    NSIndexPath *path = [NSIndexPath indexPathForRow:_aimKeys.count - 1 inSection:DOFreeFireTabAim];
    UITableViewCell *cell = [_table cellForRowAtIndexPath:path];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f", slider.value];
    DOKRWLog(@"ff: aimFovRadius -> %.0f", slider.value);
}

#pragma mark - Row model

- (NSString *)keyForPath:(NSIndexPath *)path
{
    NSArray<NSString *> *keys = [self keysForSelectedTab];
    if (path.row >= (NSInteger)keys.count) return nil;
    return keys[path.row];
}

- (NSString *)titleForKey:(NSString *)key
{
    static NSDictionary<NSString *, NSString *> *titles = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        titles = @{
            @"process" : @"Process",
            @"attach" : @"Attach",
            @"base" : @"UnityFramework base",
            @"espEnabled" : @"ESP",
            @"espShowBoxes" : @"Boxes",
            @"espShowLines" : @"Lines",
            @"espShowHealth" : @"Health",
            @"espShowNames" : @"Names",
            @"espShowDistance" : @"Distance",
            @"espShowPlayerCount" : @"Player count",
            @"espShowBones" : @"Bones",
            @"aimEnabled" : @"Aim",
            @"aimDrawFov" : @"Draw FOV",
            @"aimFovRadius" : @"FOV radius",
        };
    });
    static NSDictionary<NSString *, NSString *> *statusTitles = nil;
    static dispatch_once_t statusOnce;
    dispatch_once(&statusOnce, ^{
        statusTitles = @{@"process" : @"FreeFire process",
                         @"attach" : @"Connection",
                         @"base" : @"UnityFramework"};
    });
    return titles[key] ?: statusTitles[key] ?: key;
}

- (BOOL)ffValueForKey:(NSString *)key
{
    DOFreeFireBridge *bridge = [DOFreeFireBridge sharedInstance];
    if ([key isEqualToString:@"espEnabled"]) return bridge.espEnabled;
    if ([key isEqualToString:@"espShowBoxes"]) return bridge.espShowBoxes;
    if ([key isEqualToString:@"espShowLines"]) return bridge.espShowLines;
    if ([key isEqualToString:@"espShowHealth"]) return bridge.espShowHealth;
    if ([key isEqualToString:@"espShowNames"]) return bridge.espShowNames;
    if ([key isEqualToString:@"espShowDistance"]) return bridge.espShowDistance;
    if ([key isEqualToString:@"espShowPlayerCount"]) return bridge.espShowPlayerCount;
    if ([key isEqualToString:@"espShowBones"]) return bridge.espShowBones;
    if ([key isEqualToString:@"aimEnabled"]) return bridge.aimEnabled;
    if ([key isEqualToString:@"aimDrawFov"]) return bridge.aimDrawFov;
    return NO;
}

- (NSString *)statusDetailForKey:(NSString *)key
{
    DOFreeFireBridge *bridge = [DOFreeFireBridge sharedInstance];
    pid_t pid = [bridge findFreeFirePid];
    if ([key isEqualToString:@"process"]) {
        return pid > 0 ? [NSString stringWithFormat:@"running · pid %d", pid] : @"not running";
    }
    if ([key isEqualToString:@"attach"]) {
        return bridge.attached
            ? [NSString stringWithFormat:@"attached · pid %d", bridge.attachedPid]
            : (pid > 0 ? @"ready · tap tab to attach" : @"detached");
    }
    if ([key isEqualToString:@"base"]) {
        return bridge.unityBase
            ? [NSString stringWithFormat:@"UnityFramework 0x%llx", (unsigned long long)bridge.unityBase]
            : @"—";
    }
    return @"";
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 1;
}

- (NSArray<NSString *> *)keysForSelectedTab
{
    switch (_tabs.selectedSegmentIndex) {
        case DOFreeFireTabStatus: return _statusKeys;
        case DOFreeFireTabESP: return _espKeys;
        case DOFreeFireTabAim: return _aimKeys;
        default: return @[];
    }
}

- (NSString *)headerForSelectedTab
{
    switch (_tabs.selectedSegmentIndex) {
        case DOFreeFireTabStatus: return @"Status";
        case DOFreeFireTabESP: return @"ESP";
        case DOFreeFireTabAim: return @"Aim";
        default: return nil;
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return [self keysForSelectedTab].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    return [self headerForSelectedTab];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kCellID forIndexPath:indexPath];

    if (_tabs.selectedSegmentIndex == DOFreeFireTabStatus) {
        cell.textLabel.text = [self titleForKey:_statusKeys[indexPath.row]];
        cell.detailTextLabel.text = [self statusDetailForKey:_statusKeys[indexPath.row]];
        cell.accessoryView = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    NSString *key = [self keyForPath:indexPath];
    cell.textLabel.text = [self titleForKey:key];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    if (indexPath.section == DOFreeFireTabAim &&
        [key isEqualToString:@"aimFovRadius"]) {
        UISlider *slider = [[UISlider alloc] init];
        slider.minimumValue = 20.0f;
        slider.maximumValue = 400.0f;
        slider.value = [DOFreeFireBridge sharedInstance].aimFovRadius;
        slider.frame = CGRectMake(0, 0, 180, 31);
        [slider addTarget:self action:@selector(fovSliderChanged:) forControlEvents:UIControlEventValueChanged];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f", slider.value];
        cell.accessoryView = slider;
        return cell;
    }

    cell.detailTextLabel.text = nil;
    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = [self ffValueForKey:key];
    [sw addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    return cell;
}

@end
