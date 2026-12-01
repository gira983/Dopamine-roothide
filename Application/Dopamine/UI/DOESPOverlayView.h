//
//  DOESPOverlayView.h
//  Dopamine
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface DOESPOverlayView : UIView
+ (nullable instancetype)sharedOverlay;
- (void)show;
- (void)hide;
+ (instancetype)overlayView;
@end

NS_ASSUME_NONNULL_END
