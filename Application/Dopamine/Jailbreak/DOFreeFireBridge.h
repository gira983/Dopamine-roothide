//
//  DOFreeFireBridge.h
//  Dopamine
//
//  FreeFire attach layer. Replaces the old Processes list: the FreeFire menu
//  entry connects to the FreeFire process via kernel R/W (extmod zero +
//  CS_DEBUGGED + task_for_pid) and resolves the UnityFramework image base so
//  the function layer can act on the game exactly like the DSWUnity /
//  darksword-fun reference projects do.
//

#import <Foundation/Foundation.h>
#import <mach/mach.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString * const DOFreeFireBridgeAttachDidChangeNotification;

@interface DOFreeFireBridge : NSObject

+ (instancetype)sharedInstance;

// Returns the running FreeFire pid, or -1 when the game is not running.
- (pid_t)findFreeFirePid;
- (BOOL)isFreeFireRunning;

// Connects to FreeFire: finds the pid, zeroes extmod counters, patches
// CS_DEBUGGED, takes the task port and resolves the UnityFramework base.
// Returns nil on success.
- (nullable NSError *)attachWithError:(NSError **)error;

// Drops the task port and disables the function layer.
- (void)detach;

@property (nonatomic, readonly, getter=isAttached) BOOL attached;
@property (nonatomic, readonly) pid_t attachedPid;
@property (nonatomic, readonly) uint64_t unityBase;
@property (nonatomic, readonly, copy) NSString *statusText;

// ESP/function layer toggles (ported from the DSWUnity ESPDrawPacket flags).
@property (nonatomic, assign) BOOL espEnabled;
@property (nonatomic, assign) BOOL espShowBoxes;
@property (nonatomic, assign) BOOL espShowLines;
@property (nonatomic, assign) BOOL espShowHealth;
@property (nonatomic, assign) BOOL espShowNames;
@property (nonatomic, assign) BOOL espShowDistance;
@property (nonatomic, assign) BOOL espShowPlayerCount;
@property (nonatomic, assign) BOOL espShowBones;
@property (nonatomic, assign) BOOL aimEnabled;
@property (nonatomic, assign) float aimFovRadius;
@property (nonatomic, assign) BOOL aimDrawFov;

// State snapshot for the payload / scanner layer.
@property (nonatomic, readonly) NSDictionary *functionState;

@end

NS_ASSUME_NONNULL_END
