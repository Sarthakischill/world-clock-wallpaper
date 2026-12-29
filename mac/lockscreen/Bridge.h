// Apple's wallpaper extension interface. It is private, so there is no public header for it.
// Declarations follow the ones worked out by Phosphene (MIT, see THIRD_PARTY_NOTICES.md).
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>

@interface CAContext : NSObject
@property (readonly) unsigned int contextId;
@property (retain, nullable) CALayer *layer;
+ (nullable CAContext *)remoteContext;
- (void)invalidate;
@end

typedef void (^WCDone)(NSError * _Nullable);
typedef void (^WCReply)(id _Nullable, NSError * _Nullable);
typedef void (^WCAnswer)(BOOL, NSError * _Nullable);

/// What macOS calls on a wallpaper extension.
@protocol WallpaperExtensionXPCProtocol <NSObject>
- (void)acquireWithId:(nullable id)anId request:(nullable id)request reply:(nonnull WCReply)reply;
- (void)updateWithId:(nullable id)anId request:(nullable id)request reply:(nonnull WCDone)reply;
- (void)invalidateWithId:(nullable id)anId reply:(nonnull WCDone)reply;
- (void)snapshotWithId:(nullable id)anId reply:(nonnull WCReply)reply;
- (void)provideSettingsViewModelsWithContentTypes:(nullable id)types reply:(nonnull WCReply)reply;
- (void)addChoiceRequestWithChoiceRequest:(nullable id)request onBehalfOfProcess:(nullable id)process reply:(nonnull WCReply)reply;
- (void)removeChoiceRequestWithChoiceRequest:(nullable id)request reply:(nonnull WCDone)reply;
- (void)selectedChoicesDidChangeFor:(nullable id)anId reply:(nonnull WCDone)reply;
- (void)invokeContextMenuActionWithMenuItemID:(nullable id)menuItemID groupItemID:(nullable id)groupItemID reply:(nonnull WCDone)reply;
- (void)isChoiceDownloadedWith:(nullable id)choiceID reply:(nonnull WCAnswer)reply;
- (nullable id)downloadWithChoiceID:(nullable id)choiceID reply:(nonnull WCDone)reply;
- (void)pauseDownloadFor:(nullable id)choiceID reply:(nonnull WCDone)reply;
- (void)cancelDownloadFor:(nullable id)choiceID reply:(nonnull WCDone)reply;
- (void)resumeDownloadFor:(nullable id)choiceID reply:(nonnull WCDone)reply;
- (void)removeDownloadFor:(nullable id)choiceID reply:(nonnull WCDone)reply;
- (void)migrateSelectedChoiceFor:(nullable id)anId reply:(nonnull WCReply)reply;
- (void)migrateFrom:(nullable id)from to:(nullable id)to reply:(nonnull WCDone)reply;
- (void)skipShuffledContentWithId:(nullable id)anId reply:(nonnull WCDone)reply;
- (void)canSkipShuffledContentWithId:(nullable id)anId reply:(nonnull WCAnswer)reply;
- (void)handleDebugRequestFor:(nullable id)request reply:(nonnull WCReply)reply;
- (void)handleNotificationWithNamed:(nullable id)name reply:(nonnull WCDone)reply;
@end
