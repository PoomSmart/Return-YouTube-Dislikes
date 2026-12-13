#import <Foundation/Foundation.h>

@class GPBMessage;
@class YTIElementRenderer;

BOOL RYDPatchVideoMessage(GPBMessage *message, NSString *videoId, NSString *count, NSMutableArray *entityIds);
void RYDReloadWatchCell(YTIElementRenderer *renderer);
