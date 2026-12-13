#import <Foundation/Foundation.h>

@class YTIRenderer;

extern NSString *const RYDVideoLikeButtonID;
extern NSString *const RYDVideoDislikeButtonID;

NSString *rydCountForVideo(NSString *videoId);
YTIRenderer *rydDislikeRendererFromLike(YTIRenderer *likeRenderer, NSString *videoId, NSString *count, NSMutableArray *entityIds);
