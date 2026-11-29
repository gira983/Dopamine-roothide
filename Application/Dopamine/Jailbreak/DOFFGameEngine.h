//
//  DOFFGameEngine.h
//  Dopamine
//
//  FreeFire game data engine: reads the match state through the kernel R/W
//  chain, produces a per-frame snapshot for the ESP overlay and runs the
//  aim / speed function writes.
//

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

@interface DOFFPlayerInfo : NSObject
@property (nonatomic, assign) uint64_t kaddr;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) BOOL isBot;
@property (nonatomic, assign) BOOL isDead;
@property (nonatomic, assign) BOOL isTeammate;
@property (nonatomic, assign) int teamID;
@property (nonatomic, assign) int hp;
@property (nonatomic, assign) int maxHp;
@property (nonatomic, assign) BOOL hasHead;
@property (nonatomic, assign) BOOL hasHip;
@property (nonatomic, assign) float headX, headY, headZ;
@property (nonatomic, assign) float hipX, hipY, hipZ;
@property (nonatomic, assign) BOOL onScreen;
@property (nonatomic, assign) float screenHeadX, screenHeadY;
@property (nonatomic, assign) float screenBodyX, screenBodyY;
@property (nonatomic, assign) float crosshairDist;
@property (nonatomic, assign) float worldDist;
@end

@interface DOFFGameEngine : NSObject

+ (instancetype)sharedInstance;

- (void)start;
- (void)stop;

@property (nonatomic, readonly, copy) NSString *statusText;
@property (nonatomic, readonly) BOOL inMatch;
@property (nonatomic, readonly) NSArray<DOFFPlayerInfo *> *players;
@property (nonatomic, readonly, nullable) DOFFPlayerInfo *aimTarget;
@property (nonatomic, assign) NSInteger aimPos;
@property (nonatomic, assign) float speedMultiplier;

@end

NS_ASSUME_NONNULL_END
