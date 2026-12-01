//
//  DOFreeFireBridge.h
//  Dopamine
//
//  FreeFire attach layer. Replaces the old Processes list: the FreeFire menu
//  entry connects to the FreeFire process through the kernel R/W chain only
//  (proc_find -> task -> vm_map -> pmap -> vreadbuf) with extmod counters
//  zeroed. No task_for_pid, no CS_DEBUGGED patching, nothing detectable
//  beyond extmod. Resolves the UnityFramework image base by walking the
//  target vm_map from the kernel side, like the DSWUnity / darksword-fun
//  reference projects.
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

// Connects to FreeFire: finds the pid, zeroes extmod counters, resolves the
// UnityFramework base through the kernel chain. Returns nil on success.
- (nullable NSError *)attachWithError:(NSError **)error;

// Injects the in-process ESP payload into FreeFire and pushes the live
// kfun_esp.cfg flags. Safe to call repeatedly; only the first call injects.
- (BOOL)injectPayload;
- (void)pushPayloadConfig;

// Drops the connection and disables the function layer.
- (void)detach;

// Reads len bytes at the target's user-space address va. Returns 0 on success.
- (int)ffRead:(uint64_t)va into:(void *)outData length:(size_t)len;
- (int)ffWrite:(uint64_t)va from:(const void *)data length:(size_t)len;

@property (nonatomic, readonly, getter=isAttached) BOOL attached;
@property (nonatomic, readonly) pid_t attachedPid;
@property (nonatomic, readonly) uint64_t targetProc;
@property (nonatomic, readonly) uint64_t unityBase;
@property (nonatomic, readonly) pid_t freeFirePid;
@property (nonatomic, readonly, copy) NSString *statusText;

// ESP toggles (ported from the DSWUnity ESPDrawPacket flags).
@property (nonatomic, assign) BOOL espEnabled;
@property (nonatomic, assign) BOOL espShowBoxes;
@property (nonatomic, assign) BOOL espShowLines;
@property (nonatomic, assign) BOOL espShowHealth;
@property (nonatomic, assign) BOOL espShowNames;
@property (nonatomic, assign) BOOL espShowDistance;
@property (nonatomic, assign) BOOL espShowPlayerCount;
@property (nonatomic, assign) BOOL espShowBones;

// Aim / silent aim / movement (keys mirror the DSWUnity settings catalog).
@property (nonatomic, assign) BOOL aimEnabled;
@property (nonatomic, assign) BOOL aimShowFov;
@property (nonatomic, assign) float aimFov;
@property (nonatomic, assign) float aimSpeed;
@property (nonatomic, assign) NSInteger aimPos;
@property (nonatomic, assign) NSInteger aimTrigger;
@property (nonatomic, assign) BOOL aimIgnoreBot;
@property (nonatomic, assign) BOOL aimIgnoreKnock;
@property (nonatomic, assign) BOOL aimCheckVisible;
@property (nonatomic, assign) BOOL aimLine;
@property (nonatomic, assign) BOOL silentAim;
@property (nonatomic, assign) BOOL speedEnabled;

// State snapshot for the payload / scanner layer.
@property (nonatomic, readonly) NSDictionary *functionState;

@end

NS_ASSUME_NONNULL_END
