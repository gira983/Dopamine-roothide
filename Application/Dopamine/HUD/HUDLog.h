#ifndef HUDLog_h
#define HUDLog_h
#import "DOJailbreaker.h"
#ifndef log_debug
#define log_debug(os, fmt, ...) DOKRWLog(@"[HUD] " fmt, ##__VA_ARGS__)
#endif
#ifndef log_error
#define log_error(os, fmt, ...) DOKRWLog(@"[HUD] " fmt, ##__VA_ARGS__)
#endif
#ifndef NOTIFY_DISMISSAL_HUD
#define NOTIFY_DISMISSAL_HUD "ch.xxtou.hudapp.notification.dismiss"
#endif
#ifndef FADE_OUT_DURATION
#define FADE_OUT_DURATION 0.25
#endif
#endif
