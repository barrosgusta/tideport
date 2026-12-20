// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TPFile : NSObject
@property int index, priority;
@property (copy) NSString *path;
@property int64_t size, completed;
@end

@interface TPStatus : NSObject
@property (copy) NSString *identifier, *name, *state, *problem, *path;
@property int64_t size, downloaded, uploaded, downRate, upRate, added, lastActive, finishedSeconds, completed;
@property int seeds, leeches, position;
@property BOOL sequential, metadata;
@property double progress;
@end

typedef NS_ENUM(NSInteger, TPAction) {
    TPActionStart, TPActionStop, TPActionForce, TPActionUnforce,
    TPActionTop, TPActionUp, TPActionDown, TPActionBottom,
    TPActionCheck, TPActionAnnounce, TPActionSequential, TPActionFirstLast,
    TPActionMove, TPActionTracker, TPActionPeer, TPActionPriority
};

@interface TPSource : NSObject
@property (readonly) NSString *identifier, *name, *magnet;
@property (readonly) NSArray<TPFile *> *files;
+ (nullable instancetype)parse:(NSData *)data error:(NSError **)error;
+ (nullable instancetype)magnetLink:(NSString *)uri error:(NSError **)error;
+ (nullable NSData *)createFile:(NSString *)path format:(NSString *)format
    trackers:(NSArray<NSString *> *)trackers comment:(NSString *)comment
    privateTorrent:(BOOL)hidden progress:(BOOL (^)(int percent))progress error:(NSError **)error;
@end

// All session operations, including destruction, are serialized by the Swift engine actor.
@interface TPSession : NSObject
- (nullable instancetype)initWithFolder:(NSURL *)folder options:(NSDictionary<NSString *, NSNumber *> *)options
    localOnly:(BOOL)local interface:(nullable NSString *)device blocked:(BOOL)blocked error:(NSError **)error;
@property (readonly) NSString *version;
@property (readonly) NSInteger port, nodes;
- (BOOL)configure:(NSDictionary<NSString *, NSNumber *> *)options
    interface:(nullable NSString *)device blocked:(BOOL)blocked error:(NSError **)error;
- (BOOL)beginPreview:(TPSource *)source directory:(NSString *)path error:(NSError **)error;
- (BOOL)readPreview:(TPSource *)source error:(NSError **)error;
- (void)cancelPreview;
- (BOOL)add:(TPSource *)source directory:(NSString *)path skipped:(NSIndexSet *)skipped
    stopped:(BOOL)stopped sequential:(BOOL)sequential error:(NSError **)error;
- (nullable NSNumber *)restore:(NSString *)key data:(NSData *)data directory:(NSString *)path
    paused:(BOOL)paused repair:(BOOL)repair error:(NSError **)error;
- (BOOL)remove:(NSString *)key deleteFiles:(BOOL)files error:(NSError **)error;
- (BOOL)perform:(TPAction)action key:(NSString *)key value:(NSString *)value
    index:(int)index error:(NSError **)error;
- (nullable NSArray<TPStatus *> *)changes:(BOOL)full error:(NSError **)error;
- (nullable NSArray<TPFile *> *)files:(NSString *)key error:(NSError **)error;
- (nullable NSArray<NSDictionary<NSString *, id> *> *)trackers:(NSString *)key error:(NSError **)error;
- (nullable NSArray<NSDictionary<NSString *, id> *> *)peers:(NSString *)key error:(NSError **)error;
- (nullable NSArray<NSArray<NSNumber *> *> *)pieces:(NSString *)key error:(NSError **)error;
- (NSArray<NSString *> *)takeMessages;
- (BOOL)checkpoint:(BOOL)flush error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
