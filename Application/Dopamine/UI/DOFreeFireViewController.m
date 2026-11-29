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
#import "DOESPOverlayView.h"
#import "../Jailbreak/DOFreeFireBridge.h"
#import "../Jailbreak/DOJailbreaker.h"
#import "../Jailbreak/DOFFGameEngine.h"
#import "../Jailbreak/DOFFGameOffsets.h"

typedef NS_ENUM(NSInteger, DOFreeFireTab) {
    DOFreeFireTabStatus = 0,
    DOFreeFireTabESP,
    DOFreeFireTabAim,
    DOFreeFireTabSpeed,
    DOFreeFireTabOffsets,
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
    NSArray<NSString *> *_speedKeys;
    NSArray<NSString *> *_offsetKeys;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"FreeFire";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    _tabs = [[UISegmentedControl alloc] initWithItems:@[@"Status", @"ESP", @"Aim", @"Speed", @"Offsets"]];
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
    _aimKeys = @[@"aimEnabled", @"silentAim", @"aimShowFov", @"aimFov", @"aimSpeed",
                 @"aimTrigger", @"aimIgnoreBot", @"aimIgnoreKnock", @"aimCheckVisible", @"aimLine"];
    _speedKeys = @[@"speedEnabled", @"speedMultiplier"];
    _offsetKeys = @[@"oGameFacade", @"oMatch", @"oMatchLocalPlayer", @"oHeadNode",
                    @"oHipNode", @"oNickname", @"oIsDead", @"oAimRotation",
                    @"oRunSpeedUpScale", @"oViewMatrixOff", @"oProjMatrixOff",
                    @"oMatchPlayerDict", @"oDictEntries", @"oDictCount",
                    @"oDataPool", @"oPlayerID", @"oUserID", @"oIsClientBot",
                    @"oCameraControllerManager", @"oMainCamera", @"oCameraInner"];

    if ([DOFreeFireBridge sharedInstance].isAttached) {
        [[DOFFGameEngine sharedInstance] start];
        if ([DOFreeFireBridge sharedInstance].espEnabled) {
            [[DOESPOverlayView sharedOverlay] show];
        }
    }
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
        [[DOFFGameEngine sharedInstance] stop];
        [[DOESPOverlayView sharedOverlay] hide];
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
    NSIndexPath *path = [self indexPathForControl:sw];
    if (!path) return;

    NSString *key = [self keyForPath:path];
    if (!key || [key isEqualToString:@"aimFov"] || [key isEqualToString:@"aimSpeed"]) return;

    BOOL on = sw.isOn;
    if ([key isEqualToString:@"espEnabled"]) {
        bridge.espEnabled = on;
        if (on) [[DOESPOverlayView sharedOverlay] show];
        else [[DOESPOverlayView sharedOverlay] hide];
    }
    else if ([key isEqualToString:@"espShowBoxes"]) bridge.espShowBoxes = on;
    else if ([key isEqualToString:@"espShowLines"]) bridge.espShowLines = on;
    else if ([key isEqualToString:@"espShowHealth"]) bridge.espShowHealth = on;
    else if ([key isEqualToString:@"espShowNames"]) bridge.espShowNames = on;
    else if ([key isEqualToString:@"espShowDistance"]) bridge.espShowDistance = on;
    else if ([key isEqualToString:@"espShowPlayerCount"]) bridge.espShowPlayerCount = on;
    else if ([key isEqualToString:@"espShowBones"]) bridge.espShowBones = on;
    else if ([key isEqualToString:@"aimEnabled"]) bridge.aimEnabled = on;
    else if ([key isEqualToString:@"silentAim"]) bridge.silentAim = on;
    else if ([key isEqualToString:@"aimShowFov"]) bridge.aimShowFov = on;
    else if ([key isEqualToString:@"aimTrigger"]) bridge.aimTrigger = on ? 1 : 0;
    else if ([key isEqualToString:@"aimIgnoreBot"]) bridge.aimIgnoreBot = on;
    else if ([key isEqualToString:@"aimIgnoreKnock"]) bridge.aimIgnoreKnock = on;
    else if ([key isEqualToString:@"aimCheckVisible"]) bridge.aimCheckVisible = on;
    else if ([key isEqualToString:@"aimLine"]) bridge.aimLine = on;
    else if ([key isEqualToString:@"speedEnabled"]) {
        bridge.speedEnabled = on;
        if (on) {
            [[DOFFGameEngine sharedInstance] start];
        }
    }

    DOKRWLog(@"ff: function %@ -> %@", key, on ? @"on" : @"off");
}

- (void)speedMulChanged:(UISlider *)slider
{
    DOFFGameEngine *engine = [DOFFGameEngine sharedInstance];
    engine.speedMultiplier = slider.value;
    NSIndexPath *path = [self indexPathForControl:slider];
    if (!path) return;
    UITableViewCell *cell = [_table cellForRowAtIndexPath:path];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%.1fx", slider.value];
    DOKRWLog(@"ff: speedMultiplier -> %.2f", slider.value);
}

- (NSUInteger)offsetFieldOffsetForKey:(NSString *)key
{
    static NSDictionary<NSString *, NSNumber *> *map = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{
            @"GameFacadeTypeInfo" : @(@offset_of(GameOffsets, GameFacadeTypeInfo)),
            @"TypeInfoStatics" : @(@offset_of(GameOffsets, TypeInfoStatics)),
            @"CurrentGame" : @(@offset_of(GameOffsets, CurrentGame)),
            @"CurrentMatchGame" : @(@offset_of(GameOffsets, CurrentMatchGame)),
            @"Match" : @(@offset_of(GameOffsets, Match)),
            @"MatchLocalPlayer" : @(@offset_of(GameOffsets, MatchLocalPlayer)),
            @"CameraControllerManager" : @(@offset_of(GameOffsets, CameraControllerManager)),
            @"MainCamera" : @(@offset_of(GameOffsets, MainCamera)),
            @"CameraInner" : @(@offset_of(GameOffsets, CameraInner)),
            @"ViewMatrixOff" : @(@offset_of(GameOffsets, ViewMatrixOff)),
            @"ProjMatrixOff" : @(@offset_of(GameOffsets, ProjMatrixOff)),
            @"HeadNode" : @(@offset_of(GameOffsets, HeadNode)),
            @"HipNode" : @(@offset_of(GameOffsets, HipNode)),
            @"NeckNode" : @(@offset_of(GameOffsets, NeckNode)),
            @"PlayerID" : @(@offset_of(GameOffsets, PlayerID)),
            @"UserID" : @(@offset_of(GameOffsets, UserID)),
            @"IsClientBot" : @(@offset_of(GameOffsets, IsClientBot)),
            @"IsDead" : @(@offset_of(GameOffsets, IsDead)),
            @"DataPool" : @(@offset_of(GameOffsets, DataPool)),
            @"PlayerAttributes" : @(@offset_of(GameOffsets, PlayerAttributes)),
            @"RunSpeedUpScale" : @(@offset_of(GameOffsets, RunSpeedUpScale)),
            @"MatchPlayerDict" : @(@offset_of(GameOffsets, MatchPlayerDict)),
            @"DictEntries" : @(@offset_of(GameOffsets, DictEntries)),
            @"DictCount" : @(@offset_of(GameOffsets, DictCount)),
            @"Nickname" : @(@offset_of(GameOffsets, Nickname)),
            @"TransformInner" : @(@offset_of(GameOffsets, TransformInner)),
            @"TransformMatrix" : @(@offset_of(GameOffsets, TransformMatrix)),
            @"TransformIndex" : @(@offset_of(GameOffsets, TransformIndex)),
            @"MatrixList" : @(@offset_of(GameOffsets, MatrixList)),
            @"MatrixIndices" : @(@offset_of(GameOffsets, MatrixIndices)),
            @"BodyPartTransNode" : @(@offset_of(GameOffsets, BodyPartTransNode)),
            @"AimRotation" : @(@offset_of(GameOffsets, AimRotation)),
            @"AimRotationAux" : @(@offset_of(GameOffsets, AimRotationAux)),
            @"CurrentAimRotation" : @(@offset_of(GameOffsets, CurrentAimRotation)),
        };
    });
    return map[key].unsignedIntegerValue;
}

- (NSIndexPath *)indexPathForControl:(UIControl *)control
{
    for (UITableViewCell *cell in [_table visibleCells]) {
        if (cell.accessoryView == control) return [_table indexPathForCell:cell];
    }
    return nil;
}

- (void)fovSliderChanged:(UISlider *)slider
{
    DOFreeFireBridge *bridge = [DOFreeFireBridge sharedInstance];
    bridge.aimFov = slider.value;
    NSIndexPath *path = [self indexPathForControl:slider];
    if (!path) return;
    UITableViewCell *cell = [_table cellForRowAtIndexPath:path];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f", slider.value];
    DOKRWLog(@"ff: aimFov -> %.0f", slider.value);
}

- (void)speedSliderChanged:(UISlider *)slider
{
    DOFreeFireBridge *bridge = [DOFreeFireBridge sharedInstance];
    bridge.aimSpeed = slider.value;
    NSIndexPath *path = [self indexPathForControl:slider];
    if (!path) return;
    UITableViewCell *cell = [_table cellForRowAtIndexPath:path];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f", slider.value];
    DOKRWLog(@"ff: aimSpeed -> %.0f", slider.value);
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
            @"aimEnabled" : @"Aimbot",
            @"silentAim" : @"Silent aim",
            @"aimShowFov" : @"Draw FOV circle",
            @"aimFov" : @"FOV radius",
            @"aimSpeed" : @"Aim speed",
            @"aimTrigger" : @"Trigger bot",
            @"aimIgnoreBot" : @"Ignore bots",
            @"aimIgnoreKnock" : @"Ignore knocked",
            @"aimCheckVisible" : @"Check visibility",
            @"aimLine" : @"Aim line",
            @"speedEnabled" : @"Speed",
            @"speedMultiplier" : @"Speed multiplier",
            @"oGameFacade" : @"GameFacade_TypeInfo",
            @"oMatch" : @"Match",
            @"oMatchLocalPlayer" : @"MatchLocalPlayer",
            @"oHeadNode" : @"HeadNode",
            @"oHipNode" : @"HipNode",
            @"oNickname" : @"Nickname",
            @"oIsDead" : @"IsDead",
            @"oAimRotation" : @"AimRotation",
            @"oRunSpeedUpScale" : @"RunSpeedUpScale",
            @"oViewMatrixOff" : @"ViewMatrixOff",
            @"oProjMatrixOff" : @"ProjMatrixOff",
            @"oMatchPlayerDict" : @"MatchPlayerDict",
            @"oDictEntries" : @"DictEntries",
            @"oDictCount" : @"DictCount",
            @"oDataPool" : @"DataPool",
            @"oPlayerID" : @"PlayerID",
            @"oUserID" : @"UserID",
            @"oIsClientBot" : @"IsClientBot",
            @"oCameraControllerManager" : @"CameraControllerManager",
            @"oMainCamera" : @"MainCamera",
            @"oCameraInner" : @"CameraInner",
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
    if ([key isEqualToString:@"silentAim"]) return bridge.silentAim;
    if ([key isEqualToString:@"aimShowFov"]) return bridge.aimShowFov;
    if ([key isEqualToString:@"aimTrigger"]) return bridge.aimTrigger != 0;
    if ([key isEqualToString:@"aimIgnoreBot"]) return bridge.aimIgnoreBot;
    if ([key isEqualToString:@"aimIgnoreKnock"]) return bridge.aimIgnoreKnock;
    if ([key isEqualToString:@"aimCheckVisible"]) return bridge.aimCheckVisible;
    if ([key isEqualToString:@"aimLine"]) return bridge.aimLine;
    if ([key isEqualToString:@"speedEnabled"]) return bridge.speedEnabled;
    return NO;
}

- (NSString *)offsetValueForKey:(NSString *)key
{
    const GameOffsets *o = GameOffsetsCurrent();
    if ([key isEqualToString:@"oGameFacade"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->GameFacadeTypeInfo];
    if ([key isEqualToString:@"oMatch"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->Match];
    if ([key isEqualToString:@"oMatchLocalPlayer"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->MatchLocalPlayer];
    if ([key isEqualToString:@"oHeadNode"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->HeadNode];
    if ([key isEqualToString:@"oHipNode"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->HipNode];
    if ([key isEqualToString:@"oNickname"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->Nickname];
    if ([key isEqualToString:@"oIsDead"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->IsDead];
    if ([key isEqualToString:@"oAimRotation"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->AimRotation];
    if ([key isEqualToString:@"oRunSpeedUpScale"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->RunSpeedUpScale];
    if ([key isEqualToString:@"oViewMatrixOff"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->ViewMatrixOff];
    if ([key isEqualToString:@"oProjMatrixOff"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->ProjMatrixOff];
    if ([key isEqualToString:@"oMatchPlayerDict"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->MatchPlayerDict];
    if ([key isEqualToString:@"oDictEntries"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->DictEntries];
    if ([key isEqualToString:@"oDictCount"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->DictCount];
    if ([key isEqualToString:@"oDataPool"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->DataPool];
    if ([key isEqualToString:@"oPlayerID"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->PlayerID];
    if ([key isEqualToString:@"oUserID"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->UserID];
    if ([key isEqualToString:@"oIsClientBot"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->IsClientBot];
    if ([key isEqualToString:@"oCameraControllerManager"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->CameraControllerManager];
    if ([key isEqualToString:@"oMainCamera"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->MainCamera];
    if ([key isEqualToString:@"oCameraInner"]) return [NSString stringWithFormat:@"0x%llx", (unsigned long long)o->CameraInner];
    return @"0x0";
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
        case DOFreeFireTabSpeed: return _speedKeys;
        case DOFreeFireTabOffsets: return _offsetKeys;
        default: return @[];
    }
}

- (NSString *)headerForSelectedTab
{
    switch (_tabs.selectedSegmentIndex) {
        case DOFreeFireTabStatus: return @"Status";
        case DOFreeFireTabESP: return @"ESP";
        case DOFreeFireTabAim: return @"Aim";
        case DOFreeFireTabSpeed: return @"Speed";
        case DOFreeFireTabOffsets: return @"Offsets (GameOffsetsCurrent)";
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
    if (_tabs.selectedSegmentIndex == DOFreeFireTabOffsets) {
        cell.textLabel.text = [self titleForKey:_offsetKeys[indexPath.row]];
        cell.detailTextLabel.text = [self offsetValueForKey:_offsetKeys[indexPath.row]];
        cell.accessoryView = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    cell.detailTextLabel.text = nil;

    NSString *key = [self keyForPath:indexPath];
    cell.textLabel.text = [self titleForKey:key];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    if (_tabs.selectedSegmentIndex == DOFreeFireTabAim &&
        [key isEqualToString:@"aimFov"]) {
        UISlider *slider = [[UISlider alloc] init];
        slider.minimumValue = 20.0f;
        slider.maximumValue = 400.0f;
        slider.value = [DOFreeFireBridge sharedInstance].aimFov;
        slider.frame = CGRectMake(0, 0, 180, 31);
        [slider addTarget:self action:@selector(fovSliderChanged:) forControlEvents:UIControlEventValueChanged];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f", slider.value];
        cell.accessoryView = slider;
        return cell;
    }

    if (_tabs.selectedSegmentIndex == DOFreeFireTabSpeed &&
        [key isEqualToString:@"speedMultiplier"]) {
        UISlider *slider = [[UISlider alloc] init];
        slider.minimumValue = 1.0f;
        slider.maximumValue = 4.0f;
        slider.value = [DOFFGameEngine sharedInstance].speedMultiplier;
        slider.frame = CGRectMake(0, 0, 180, 31);
        [slider addTarget:self action:@selector(speedMulChanged:) forControlEvents:UIControlEventValueChanged];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%.1fx", slider.value];
        cell.accessoryView = slider;
        return cell;
    }

    if (_tabs.selectedSegmentIndex == DOFreeFireTabOffsets) {
        const GameOffsets *o = GameOffsetsCurrent();
        uint64_t v = *(const uint64_t *)((const char *)o + [self offsetFieldOffsetForKey:key]);
        cell.textLabel.text = [self titleForKey:key];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"0x%llx", (unsigned long long)v];
        cell.accessoryView = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    if (_tabs.selectedSegmentIndex == DOFreeFireTabAim &&
        [key isEqualToString:@"aimSpeed"]) {
        UISlider *slider = [[UISlider alloc] init];
        slider.minimumValue = 100.0f;
        slider.maximumValue = 2000.0f;
        slider.value = [DOFreeFireBridge sharedInstance].aimSpeed;
        slider.frame = CGRectMake(0, 0, 180, 31);
        [slider addTarget:self action:@selector(speedSliderChanged:) forControlEvents:UIControlEventValueChanged];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f", slider.value];
        cell.accessoryView = slider;
        return cell;
    }

    if (_tabs.selectedSegmentIndex == DOFreeFireTabSpeed &&
        [key isEqualToString:@"speedMultiplier"]) {
        UISlider *slider = [[UISlider alloc] init];
        slider.minimumValue = 1.0f;
        slider.maximumValue = 3.0f;
        slider.value = [DOFFGameEngine sharedInstance].speedMultiplier;
        slider.frame = CGRectMake(0, 0, 180, 31);
        [slider addTarget:self action:@selector(speedMulChanged:) forControlEvents:UIControlEventValueChanged];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%.2fx", slider.value];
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
