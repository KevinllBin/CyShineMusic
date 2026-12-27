#import <Foundation/Foundation.h>
#import "bass.h"

/// Owns one channel and its FX chain. All controls run on the player's queue.
@interface CYBassStream : NSObject

@property(nonatomic, readonly) HSTREAM handle;
@property(nonatomic, readonly) BOOL remote;
@property(nonatomic, readonly) int64_t positionMs;
@property(nonatomic, readonly) int64_t durationMs;
@property(nonatomic, readonly) int64_t bufferedMs;

+ (instancetype)open:(NSDictionary *)arguments token:(NSObject *)token;
- (int)setEqualizer:(NSDictionary *)config;
- (BOOL)seek:(int64_t)milliseconds;

@end
