#import <YouTubeHeader/ELMPBVideoActionBarModel.h>
#import <YouTubeHeader/YTIButtonViewModel.h>
#import <YouTubeHeader/YTICompactifyVideoActionBarViewModel.h>
#import <YouTubeHeader/YTIElementRenderer.h>
#import <YouTubeHeader/YTIRenderer.h>
#import <YouTubeHeader/YTISegmentedLikeDislikeButtonViewModel.h>
#import <YouTubeHeader/YTElementCellViewController.h>
#import <YouTubeHeader/YTSectionController.h>
#import "Shorts.h"
#import "Video.h"
#import "Vote.h"

// ELMPBVideoActionBarStyle. Size-to-content is the layout that builds a title node.
// Anchored icons, compact, and non-scrollable keep the icon row under video_action_bar_cell.
static const int RYDActionBarStyleSizeToContent = 1;
static const int RYDButtonSizeDefault = 1;
static const int RYDButtonSizeCompact = 2;

static NSMapTable *rydWatchCells(void) {
    static NSMapTable *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = [NSMapTable weakToWeakObjectsMapTable];
    });
    return table;
}

static BOOL rydShowVideoTitles(GPBMessage *message) {
    Class compactBarClass = %c(YTICompactifyVideoActionBarViewModel);
    Class actionBarClass = %c(ELMPBVideoActionBarModel);
    BOOL compact = compactBarClass && [message isKindOfClass:compactBarClass];
    BOOL actionBar = actionBarClass && [message isKindOfClass:actionBarClass];
    if (!compact && !actionBar) return NO;
    int style = compact
        ? ((YTICompactifyVideoActionBarViewModel *)message).barStyle
        : ((ELMPBVideoActionBarModel *)message).barStyle;
    // 2 anchored icons, 4 compact, 5 non-scrollable. Those are the icon rows.
    if (style != 2 && style != 4 && style != 5) return NO;
    if (compact)
        ((YTICompactifyVideoActionBarViewModel *)message).barStyle = RYDActionBarStyleSizeToContent;
    else
        ((ELMPBVideoActionBarModel *)message).barStyle = RYDActionBarStyleSizeToContent;
    return YES;
}

BOOL RYDPatchVideoMessage(GPBMessage *message, NSString *videoId, NSString *count, NSMutableArray *entityIds) {
    if ([message isKindOfClass:%c(YTIButtonViewModel)]) {
        YTIButtonViewModel *button = (YTIButtonViewModel *)message;
        if (!button.hasAccessibilityId || ![button.accessibilityId isEqualToString:RYDVideoDislikeButtonID]) return NO;
        NSString *known = count.length ? count : rydCountForVideo(entityIds.firstObject);
        if (known.length == 0) known = rydCountForVideo(videoId);
        NSString *title = known.length ? known : FETCHING;
        BOOL changed = NO;
        if (![button.title isEqualToString:title]) {
            button.title = title;
            changed = YES;
        }
        if (button.enableIconButton) {
            button.enableIconButton = NO;
            changed = YES;
        }
        if (button.hasButtonSize && button.buttonSize == RYDButtonSizeCompact) {
            button.buttonSize = RYDButtonSizeDefault;
            changed = YES;
        }
        return changed;
    }
    BOOL changed = rydShowVideoTitles(message);
    if ([message isKindOfClass:%c(YTISegmentedLikeDislikeButtonViewModel)]) {
        YTISegmentedLikeDislikeButtonViewModel *bar = (YTISegmentedLikeDislikeButtonViewModel *)message;
        if (bar.hasLikeButtonViewModel && !bar.hasDislikeButtonViewModel) {
            YTIRenderer *dislike = rydDislikeRendererFromLike(bar.likeButtonViewModel, videoId, count, entityIds);
            if (dislike) {
                bar.dislikeButtonViewModel = dislike;
                changed = YES;
            }
        }
    }
    return changed;
}

void RYDReloadWatchCell(YTIElementRenderer *renderer) {
    if (!renderer) return;
    YTElementCellViewController *cell = nil;
    @synchronized (rydWatchCells()) {
        cell = [rydWatchCells() objectForKey:renderer];
    }
    id parent = cell.parentResponder;
    id delegate = cell.sectionControllerDelegate;
    if ([parent isKindOfClass:%c(YTSectionController)] && [delegate respondsToSelector:@selector(reloadCellsInSectionController:)])
        [delegate reloadCellsInSectionController:parent];
}

%hook YTElementCellViewController

- (id)initWithRenderer:(YTIElementRenderer *)renderer parentResponder:(id)responder {
    id controller = %orig;
    if (renderer && controller) {
        @synchronized (rydWatchCells()) {
            [rydWatchCells() setObject:controller forKey:renderer];
        }
    }
    return controller;
}

%end
