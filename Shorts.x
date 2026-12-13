#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <YouTubeHeader/ASDisplayNode.h>
#import <YouTubeHeader/ELMComponent.h>
#import <YouTubeHeader/ELMNNodeTreeProcessor.h>
#import <YouTubeHeader/ELMContainerNode.h>
#import <YouTubeHeader/ELMPBElement.h>
#import <YouTubeHeader/ELMTextNode.h>
#import <YouTubeHeader/GoogleGlobalExtensionRegistry.h>
#import <YouTubeHeader/GPBDescriptor.h>
#import <YouTubeHeader/GPBExtensionDescriptor.h>
#import <YouTubeHeader/GPBExtensionRegistry.h>
#import <YouTubeHeader/GPBMessage.h>
#import <YouTubeHeader/NSArray+YouTube.h>
#import <YouTubeHeader/YTELMView.h>
#import <YouTubeHeader/YTIButtonViewModel.h>
#import <YouTubeHeader/YTICommand.h>
#import <YouTubeHeader/YTIDislikeButtonViewModel.h>
#import <YouTubeHeader/YTIElementRenderer.h>
#import <YouTubeHeader/YTILikeButtonViewModel.h>
#import <YouTubeHeader/YTILikeStatusEntity.h>
#import <YouTubeHeader/YTLikeStatus.h>
#import <YouTubeHeader/YTILikeEndpoint.h>
#import <YouTubeHeader/YTILikeTarget.h>
#import <YouTubeHeader/YTIReelActionBarViewModel.h>
#import <YouTubeHeader/YTIRenderer.h>
#import <YouTubeHeader/YTIToggleButtonViewModel.h>
#import <YouTubeHeader/YTReelElementAsyncComponentView.h>
#import <YouTubeHeader/YTReelModel.h>
#import <YouTubeHeader/YTReelWatchPlaybackOverlayView.h>
#import <YouTubeHeader/YTShortsPlayerViewController.h>
#import "Tweak.h"
#import "Video.h"
#import "TweakSettings.h"
#import "Vote.h"

static NSString *const RYDReelLikeButtonID = @"id.reel_like_button";
static NSString *const RYDReelLikeToggledID = @"id.reel_like_toggled_button";
static NSString *const RYDReelDislikeButtonID = @"id.reel_dislike_button";
static NSString *const RYDReelDislikeToggledID = @"id.reel_dislike_toggled_button";
NSString *const RYDVideoLikeButtonID = @"id.video.like.button";
NSString *const RYDVideoDislikeButtonID = @"id.video.dislike.button";
// YTIRenderer extension. Same number in 20.21.6 and 21.49.5.
static const NSInteger RYDDislikeButtonExtensionField = 0x1CE244C2;

@interface YTReelWatchPlaybackOverlayView (RYD)
@property (nonatomic, assign) BOOL didGetVote;
@end

static NSMutableDictionary<NSString *, NSString *> *rydCounts(void) {
    static NSMutableDictionary *counts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        counts = [NSMutableDictionary new];
    });
    return counts;
}

NSString *rydCountForVideo(NSString *videoId) {
    if (videoId.length == 0) return nil;
    @synchronized (rydCounts()) {
        return rydCounts()[videoId];
    }
}

static void rydStoreCount(NSString *videoId, NSString *count) {
    if (videoId.length == 0 || count.length == 0) return;
    @synchronized (rydCounts()) {
        rydCounts()[videoId] = count;
    }
}

static NSString *rydHasKey(NSString *name) {
    if (name.length == 0) return nil;
    return [NSString stringWithFormat:@"has%@%@", [[name substringToIndex:1] uppercaseString], [name substringFromIndex:1]];
}

static GPBExtensionDescriptor *rydExtension(GPBMessage *message, NSString *suffix) {
    for (GPBExtensionDescriptor *extension in [message extensionsCurrentlySet]) {
        if ([extension.singletonName hasSuffix:suffix]) return extension;
    }
    return nil;
}

// Descriptor names are the proto field (buttonViewModels). The getter is buttonViewModelsArray.
static NSArray *rydArrayField(GPBMessage *message, NSString *name) {
    NSString *arrayName = [name hasSuffix:@"Array"] ? name : [name stringByAppendingString:@"Array"];
    @try {
        id count = [message valueForKey:[arrayName stringByAppendingString:@"_Count"]];
        if (![count respondsToSelector:@selector(unsignedIntegerValue)]) return nil;
        if ([count unsignedIntegerValue] == 0) return @[];
        id items = [message valueForKey:arrayName];
        return [items isKindOfClass:[NSArray class]] ? items : nil;
    } @catch (id ex) {
        return nil;
    }
}

static void rydWalk(GPBMessage *message, NSHashTable *seen, BOOL *stop, void (^visitor)(GPBMessage *message)) {
    if (*stop || ![message isKindOfClass:%c(GPBMessage)] || [seen containsObject:message]) return;
    [seen addObject:message];
    visitor(message);
    if (*stop) return;
    for (GPBFieldDescriptor *field in [[message descriptor] fields]) {
        NSArray *items = rydArrayField(message, field.name);
        if (items) {
            for (id item in items) {
                if (*stop) return;
                rydWalk(item, seen, stop, visitor);
                if (*stop || [item isKindOfClass:%c(GPBMessage)]) continue;
                @try {
                    rydWalk([item valueForKey:@"button"], seen, stop, visitor);
                } @catch (id ex) {}
            }
            continue;
        }
        id value = nil;
        @try {
            if (![[message valueForKey:rydHasKey(field.name)] boolValue]) continue;
            value = [message valueForKey:field.name];
        } @catch (id ex) {
            continue;
        }
        rydWalk(value, seen, stop, visitor);
    }
    for (GPBExtensionDescriptor *extension in [message extensionsCurrentlySet]) {
        id value = [message getExtension:extension];
        if ([value isKindOfClass:[NSArray class]]) {
            for (id item in value) rydWalk(item, seen, stop, visitor);
        } else {
            rydWalk(value, seen, stop, visitor);
        }
    }
}

static void rydVisit(GPBMessage *message, void (^visitor)(GPBMessage *message)) {
    BOOL stop = NO;
    rydWalk(message, [NSHashTable weakObjectsHashTable], &stop, visitor);
}

static NSString *rydDislikeIcon(NSString *icon, BOOL filled, BOOL video) {
    if (video) {
        NSString *mapped = [icon stringByReplacingOccurrencesOfString:@"thumb_up" withString:@"thumb_down"];
        if (mapped.length && ![mapped isEqualToString:icon]) return mapped;
        return filled ? @"youtube_fill_experimental/thumb_down_24pt" : @"youtube_outline_experimental/thumb_down_24pt";
    }
    NSString *mapped = [icon stringByReplacingOccurrencesOfString:@"_like_" withString:@"_dislike_"];
    if (mapped.length && ![mapped isEqualToString:icon]) return mapped;
    return filled ? @"ic_shorts_dislike_fill_32dp" : @"ic_shorts_dislike_outline_32dp";
}

static void rydRetitleButton(YTIRenderer *renderer, NSString *count, BOOL filled, BOOL video) {
    rydVisit(renderer, ^(GPBMessage *message) {
        if (![message isKindOfClass:%c(YTIButtonViewModel)]) return;
        YTIButtonViewModel *button = (YTIButtonViewModel *)message;
        if (!button.hasAccessibilityId) return;
        BOOL reelDefault = [button.accessibilityId isEqualToString:RYDReelLikeButtonID];
        BOOL reelToggled = [button.accessibilityId isEqualToString:RYDReelLikeToggledID];
        BOOL videoLike = [button.accessibilityId isEqualToString:RYDVideoLikeButtonID];
        if (!reelDefault && !reelToggled && !videoLike) return;
        button.accessibilityId = video ? RYDVideoDislikeButtonID : (filled ? RYDReelDislikeToggledID : RYDReelDislikeButtonID);
        // iconName is a oneof. Assigning it clears an embedded heart image.
        button.iconName = rydDislikeIcon(button.iconName, filled, video);
        if (video || button.title.length) button.title = count;
        if (button.hasAccessibilityText) button.accessibilityText = @"Dislike";
        if (!button.hasOnTap) return;
        rydVisit(button.onTap, ^(GPBMessage *command) {
            if (![command isKindOfClass:%c(YTICommand)]) return;
            YTICommand *innertube = (YTICommand *)command;
            if (!innertube.hasLikeEndpoint) return;
            innertube.likeEndpoint.status = filled ? YTLikeStatusNeutral : YTLikeStatusDislike;
        });
    });
}

static void rydRetitle(YTIRenderer *toggle, NSString *count, BOOL disliked) {
    rydVisit(toggle, ^(GPBMessage *message) {
        if (![message isKindOfClass:%c(YTIToggleButtonViewModel)]) return;
        YTIToggleButtonViewModel *toggleButton = (YTIToggleButtonViewModel *)message;
        BOOL video = NO;
        if (toggleButton.hasDefaultButtonViewModel) {
            __block BOOL seenVideo = NO;
            rydVisit(toggleButton.defaultButtonViewModel, ^(GPBMessage *node) {
                if (seenVideo || ![node isKindOfClass:%c(YTIButtonViewModel)]) return;
                YTIButtonViewModel *button = (YTIButtonViewModel *)node;
                seenVideo = button.hasAccessibilityId && [button.accessibilityId isEqualToString:RYDVideoLikeButtonID];
            });
            video = seenVideo;
            rydRetitleButton(toggleButton.defaultButtonViewModel, count, NO, video);
        }
        if (toggleButton.hasToggledButtonViewModel)
            rydRetitleButton(toggleButton.toggledButtonViewModel, count, YES, video);
        if (disliked) toggleButton.isToggled = YES;
    });
}

static NSString *rydVideoId(GPBMessage *message) {
    __block NSString *videoId = nil;
    rydVisit(message, ^(GPBMessage *node) {
        if (videoId || ![node isKindOfClass:%c(YTILikeEndpoint)]) return;
        YTILikeEndpoint *endpoint = (YTILikeEndpoint *)node;
        if (endpoint.hasTarget && endpoint.target.hasVideoId) videoId = endpoint.target.videoId;
    });
    return videoId;
}

static GPBExtensionDescriptor *rydDislikeExtension(YTIRenderer *renderer) {
    static GPBExtensionDescriptor *extension;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        id registry = [%c(GoogleGlobalExtensionRegistry) extensionRegistry];
        extension = [registry extensionForDescriptor:[renderer descriptor] fieldNumber:RYDDislikeButtonExtensionField];
    });
    return extension;
}

// likeStatusEntityKey is base64. Field 2 of that payload is the video id (21.49 has no like endpoint).
static NSString *rydVideoIdFromEntityKey(NSString *key) {
    if (key.length == 0) return nil;
    NSString *decoded = key.stringByRemovingPercentEncoding ?: key;
    NSString *b64 = [[decoded stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    NSData *data = [[NSData alloc] initWithBase64EncodedString:b64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
    const uint8_t *bytes = data.bytes;
    NSUInteger i = 0, n = data.length;
    while (i < n) {
        uint8_t tag = bytes[i++];
        if ((tag & 7) == 2) {
            if (i >= n) return nil;
            NSUInteger length = bytes[i++];
            if (i + length > n) return nil;
            if ((tag >> 3) == 2)
                return [[NSString alloc] initWithBytes:bytes + i length:length encoding:NSUTF8StringEncoding];
            i += length;
        } else if ((tag & 7) == 0) {
            while (i < n && (bytes[i++] & 0x80)) {}
        } else {
            return nil;
        }
    }
    return nil;
}

static YTIRenderer *rydItemRenderer(id item) {
    if ([item isKindOfClass:%c(YTIRenderer)]) return item;
    @try {
        id button = [item valueForKey:@"button"];
        if ([button isKindOfClass:%c(YTIRenderer)]) return button;
    } @catch (id ex) {}
    return nil;
}

static BOOL rydToggleIsAction(YTIRenderer *toggle) {
    __block BOOL match = NO;
    rydVisit(toggle, ^(GPBMessage *message) {
        if (match || ![message isKindOfClass:%c(YTIButtonViewModel)]) return;
        YTIButtonViewModel *button = (YTIButtonViewModel *)message;
        if (!button.hasAccessibilityId) return;
        NSString *identifier = button.accessibilityId;
        match = [identifier isEqualToString:RYDReelLikeButtonID] || [identifier isEqualToString:RYDReelLikeToggledID] || [identifier isEqualToString:RYDVideoLikeButtonID];
    });
    return match;
}

YTIRenderer *rydDislikeRendererFromLike(YTIRenderer *likeRenderer, NSString *videoId, NSString *count, NSMutableArray *entityIds) {
    GPBExtensionDescriptor *likeExtension = rydExtension(likeRenderer, @"_likeButtonViewModel");
    if (!likeExtension) return nil;
    YTILikeButtonViewModel *likeButton = [likeRenderer getExtension:likeExtension];
    if (!likeButton.hasToggleButtonViewModel || !rydToggleIsAction(likeButton.toggleButtonViewModel)) return nil;
    GPBExtensionDescriptor *dislikeExtension = rydDislikeExtension(likeRenderer);
    if (!dislikeExtension) return nil;
    NSString *entityId = likeButton.hasLikeStatusEntityKey ? rydVideoIdFromEntityKey(likeButton.likeStatusEntityKey) : nil;
    if (entityId.length && entityIds.count == 0) [entityIds addObject:entityId];
    NSString *countId = videoId.length ? videoId : entityId;
    if (count.length == 0) count = rydCountForVideo(countId) ?: rydCountForVideo(rydVideoId(likeButton)) ?: FETCHING;
    BOOL disliked = likeButton.hasLikeStatusEntity && likeButton.likeStatusEntity.hasLikeStatus && likeButton.likeStatusEntity.likeStatus == YTLikeStatusDislike;
    YTIRenderer *toggle = [likeButton.toggleButtonViewModel copy];
    rydRetitle(toggle, count, disliked);
    YTIDislikeButtonViewModel *dislikeButton = [[%c(YTIDislikeButtonViewModel) alloc] init];
    dislikeButton.toggleButtonViewModel = toggle;
    if (likeButton.hasLikeStatusEntity)
        dislikeButton.likeStatusEntity = [likeButton.likeStatusEntity copy];
    if (likeButton.hasLikeStatusEntityKey)
        dislikeButton.dislikeEntityKey = likeButton.likeStatusEntityKey;
    YTIRenderer *dislikeRenderer = [[%c(YTIRenderer) alloc] init];
    [dislikeRenderer setExtension:dislikeExtension value:dislikeButton];
    return dislikeRenderer;
}

static BOOL rydInsertDislike(NSMutableArray *buttons, NSString *videoId, NSString *count, NSMutableArray *entityIds) {
    NSUInteger likeIndex = NSNotFound;
    id likeItem = nil;
    YTIRenderer *likeRenderer = nil;
    for (NSUInteger index = 0; index < buttons.count; index++) {
        YTIRenderer *renderer = rydItemRenderer(buttons[index]);
        if (!renderer || !rydExtension(renderer, @"_likeButtonViewModel")) continue;
        likeIndex = index;
        likeItem = buttons[index];
        likeRenderer = renderer;
        break;
    }
    if (!likeRenderer) return NO;
    if (likeIndex + 1 < buttons.count) {
        YTIRenderer *next = rydItemRenderer(buttons[likeIndex + 1]);
        if (next && rydExtension(next, @"_dislikeButtonViewModel")) return NO;
    }
    YTIRenderer *dislikeRenderer = rydDislikeRendererFromLike(likeRenderer, videoId, count, entityIds);
    if (!dislikeRenderer) return NO;
    id dislikeItem = dislikeRenderer;
    if (![likeItem isKindOfClass:%c(YTIRenderer)]) {
        dislikeItem = [likeItem copy];
        @try {
            [dislikeItem setValue:dislikeRenderer forKey:@"button"];
        } @catch (id ex) {
            return NO;
        }
    }
    [buttons insertObject:dislikeItem atIndex:likeIndex + 1];
    return YES;
}

static NSMutableArray *rydMutableArrayField(GPBMessage *message, NSString *name) {
    if (rydArrayField(message, name).count == 0) return nil;
    NSString *arrayName = [name hasSuffix:@"Array"] ? name : [name stringByAppendingString:@"Array"];
    @try {
        id value = [message valueForKey:arrayName];
        if ([value isKindOfClass:[NSMutableArray class]]) return value;
    } @catch (id ex) {}
    return nil;
}

static BOOL rydPatchMessage(GPBMessage *message, NSString *videoId, NSString *count, NSMutableArray *entityIds) {
    if ([message isKindOfClass:%c(YTIButtonViewModel)])
        return RYDPatchVideoMessage(message, videoId, count, entityIds);
    if ([message isKindOfClass:%c(YTILikeButtonViewModel)]) {
        YTILikeButtonViewModel *likeButton = (YTILikeButtonViewModel *)message;
        if (!likeButton.hasToggleButtonViewModel || !rydToggleIsAction(likeButton.toggleButtonViewModel)) return NO;
        NSString *entityId = likeButton.hasLikeStatusEntityKey ? rydVideoIdFromEntityKey(likeButton.likeStatusEntityKey) : nil;
        if (entityId.length && entityIds.count == 0) [entityIds addObject:entityId];
        return NO;
    }
    BOOL changed = RYDPatchVideoMessage(message, videoId, count, entityIds);
    for (GPBFieldDescriptor *field in [[message descriptor] fields]) {
        NSMutableArray *buttons = rydMutableArrayField(message, field.name);
        if (buttons && rydInsertDislike(buttons, videoId, count, entityIds)) changed = YES;
    }
    return changed;
}

static NSData *rydElementWithDislike(NSData *data, NSString *videoId, NSString *count, NSString **entityVideoId) {
    id registry = [%c(GoogleGlobalExtensionRegistry) extensionRegistry];
    ELMPBElement *element = [%c(ELMPBElement) parseFromData:data extensionRegistry:registry error:nil];
    if (!element) return data;
    __block BOOL changed = NO;
    BOOL stop = NO;
    NSMutableArray *entityIds = [NSMutableArray array];
    rydWalk(element, [NSHashTable weakObjectsHashTable], &stop, ^(GPBMessage *message) {
        if (rydPatchMessage(message, videoId, count, entityIds)) changed = YES;
    });
    if (entityVideoId) *entityVideoId = entityIds.firstObject;
    return changed ? [element data] : data;
}

static NSString *rydActiveVideoId;

static BOOL rydDataHas(NSData *data, NSString *needle) {
    if (data.length == 0 || needle.length == 0) return NO;
    NSData *bytes = [needle dataUsingEncoding:NSUTF8StringEncoding];
    return [data rangeOfData:bytes options:0 range:NSMakeRange(0, data.length)].location != NSNotFound;
}

static BOOL nodeHasIdentifier(ASDisplayNode *node, NSString *identifier) {
    if ([node.accessibilityIdentifier isEqualToString:identifier]) return YES;
    for (ASDisplayNode *child in node.yogaChildren) {
        if (nodeHasIdentifier(child, identifier)) return YES;
    }
    return NO;
}

static void rydRefreshOverlay(YTReelWatchPlaybackOverlayView *overlay, NSString *videoId, NSString *count);

static BOOL shortsElementCount(YTReelWatchPlaybackOverlayView *self, NSString *videoId) {
    YTELMView *elmView = nil;
    @try {
        elmView = [self valueForKey:@"_actionBarView"];
    } @catch (id ex) {}
    if (elmView == nil) {
        @try {
            YTReelElementAsyncComponentView *view = [self valueForKey:@"_actionBarComponentView"];
            elmView = [view valueForKey:@"_elementView"];
        } @catch (id ex) {}
    }
    BOOL isNested = NO;
    if (elmView == nil) {
        @try {
            YTReelElementAsyncComponentView *playerOverlayView = [self valueForKey:@"_playerOverlayView"];
            elmView = [playerOverlayView valueForKey:@"_elementView"];
            isNested = YES;
        } @catch (id ex) {}
    }
    if (elmView == nil) return NO;
    if ([elmView isKindOfClass:%c(YTReelWatchActionBarView)])
        elmView = [elmView valueForKey:@"_actionBarElement"];
    ELMContainerNode *containerNode;
    if (isNested) {
        ELMContainerNode *node = [elmView valueForKey:@"_rootNode"];
        node = [node.yogaChildren firstObject];
        containerNode = [node.yogaChildren yt_objectAtIndexOrNil:1];
    } else
        containerNode = [elmView valueForKey:@"_rootNode"];
    if (!nodeHasIdentifier(containerNode, RYDReelDislikeButtonID)) {
        BOOL templateDislike = NO;
        @try {
            ASDisplayNode *second = [containerNode.yogaChildren yt_objectAtIndexOrNil:1];
            ELMComponent *component = [[second controller] owningComponent];
            if ([component owningComponent]) component = [component owningComponent];
            templateDislike = [[component templateURI] hasPrefix:@"reel_dislike_button"];
        } @catch (id ex) {}
        if (!templateDislike) return NO;
    }
    ELMContainerNode *likeNode = [containerNode.yogaChildren firstObject];
    ELMContainerNode *dislikeNode = [containerNode.yogaChildren yt_objectAtIndexOrNil:1];
    BOOL foundLikeButton = NO;
    BOOL foundDislikeButton = NO;
    @try {
        ELMComponent *likeOwningComponent = [[likeNode controller] owningComponent];
        if ([likeOwningComponent owningComponent]) likeOwningComponent = [likeOwningComponent owningComponent];
        foundLikeButton = [[likeOwningComponent templateURI] hasPrefix:@"reel_like_button"];
        ELMComponent *dislikeOwningComponent = [[dislikeNode controller] owningComponent];
        if ([dislikeOwningComponent owningComponent]) dislikeOwningComponent = [dislikeOwningComponent owningComponent];
        foundDislikeButton = [[dislikeOwningComponent templateURI] hasPrefix:@"reel_dislike_button"];
    } @catch (id ex) {}
    if (!foundLikeButton) {
        do {
            likeNode = [likeNode.yogaChildren firstObject];
        } while ([likeNode.accessibilityIdentifier isEqualToString:RYDReelLikeButtonID]);
        do {
            likeNode = [likeNode.yogaChildren firstObject];
        } while (likeNode.yogaChildren.count == 1);
    }
    if (!foundDislikeButton) {
        do {
            dislikeNode = [dislikeNode.yogaChildren firstObject];
        } while ([dislikeNode.accessibilityIdentifier isEqualToString:RYDReelDislikeButtonID]);
        do {
            dislikeNode = [dislikeNode.yogaChildren firstObject];
        } while (dislikeNode.yogaChildren.count == 1);
    }
    NSArray *likeChildren = likeNode.yogaChildren;
    if (likeChildren.count == 1) likeChildren = ((ASDisplayNode *)[likeNode.yogaChildren firstObject]).yogaChildren;
    ELMTextNode *shortLikeTextNode = [likeChildren yt_objectAtIndexOrNil:1];
    NSArray *dislikeChildren = dislikeNode.yogaChildren;
    if (dislikeChildren.count == 1) dislikeChildren = ((ASDisplayNode *)[dislikeNode.yogaChildren firstObject]).yogaChildren;
    ELMTextNode *shortDislikeTextNode = [dislikeChildren yt_objectAtIndexOrNil:1];
    if (shortLikeTextNode == nil || shortDislikeTextNode == nil || ![shortLikeTextNode isKindOfClass:%c(ELMTextNode)] || ![shortDislikeTextNode isKindOfClass:%c(ELMTextNode)])
        return NO;
    __block NSMutableAttributedString *shortMutableDislikeText = [[NSMutableAttributedString alloc] initWithAttributedString:shortLikeTextNode.attributedText];
    shortMutableDislikeText.mutableString.string = FETCHING;
    shortDislikeTextNode.attributedText = shortMutableDislikeText;
    getVoteAndModifyButtons(
        videoId,
        -1,
        ^(NSString *likeCount, NSNumber *likeNumber) {
            NSMutableAttributedString *shortMutableLikeText = [[NSMutableAttributedString alloc] initWithAttributedString:shortLikeTextNode.attributedText];
            shortMutableLikeText.mutableString.string = likeCount;
            shortLikeTextNode.attributedText = shortMutableLikeText;
            shortLikeTextNode.accessibilityLabel = likeCount;
        },
        ^(NSString *dislikeCount, NSNumber *dislikeNumber) {
            rydStoreCount(videoId, dislikeCount);
            shortMutableDislikeText.mutableString.string = dislikeCount;
            shortDislikeTextNode.attributedText = shortMutableDislikeText;
            shortDislikeTextNode.accessibilityLabel = dislikeCount;
            rydRefreshOverlay(self, videoId, dislikeCount);
        }
    );
    self.didGetVote = YES;
    return YES;
}

static NSString *rydOverlayVideoId(YTReelWatchPlaybackOverlayView *overlay) {
    id spvc = [overlay parentResponder];
    YTReelModel *model = nil;
    @try {
        model = [spvc valueForKey:@"_model"];
    } @catch (id ex) {}
    if ([model respondsToSelector:@selector(videoId)]) {
        NSString *videoId = model.videoId;
        if (videoId.length) return videoId;
    }
    NSString *videoId = nil;
    @try {
        videoId = model.endpoint.reelWatchEndpoint.videoId;
    } @catch (id ex) {
        @try {
            videoId = [model command].reelWatchEndpoint.videoId;
        } @catch (id ex2) {}
    }
    if (videoId.length == 0 && [spvc isKindOfClass:%c(YTShortsPlayerViewController)]) {
        @try {
            videoId = [[[(YTShortsPlayerViewController *)spvc currentVideo] singleVideo] videoId];
        } @catch (id ex) {}
    }
    return videoId;
}

static NSCache *rydElements(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
    });
    return cache;
}

static NSData *rydPatchedElementData(NSData *data, NSString *videoId, NSString *count, NSString **entityVideoId) {
    BOOL reelLike = rydDataHas(data, RYDReelLikeButtonID);
    BOOL videoLike = rydDataHas(data, RYDVideoLikeButtonID);
    BOOL videoDislike = rydDataHas(data, RYDVideoDislikeButtonID);
    if (!reelLike && !videoLike && !videoDislike) return data;
    // Shorts bytes that already contain the dislike button were written with the count.
    if (reelLike && rydDataHas(data, RYDReelDislikeButtonID) && !videoLike && !videoDislike) return data;
    // Watch titles change again when the vote returns, so those bytes stay uncached.
    BOOL video = videoLike || videoDislike;
    NSData *cached = (video || count.length) ? nil : [rydElements() objectForKey:data];
    if (cached) return cached == data ? data : cached;
    NSData *patched = rydElementWithDislike(data, videoId, count, entityVideoId);
    if (patched == data) {
        if (!video) [rydElements() setObject:data forKey:data];
        return data;
    }
    if (!video && count.length == 0 && !rydDataHas(patched, FETCHING)) [rydElements() setObject:patched forKey:data];
    return patched;
}

static const void *RYDElementBytesKey = &RYDElementBytesKey;

static GPBExtensionDescriptor *rydElementBytesExtension(YTIElementRenderer *renderer, NSData **bytes) {
    for (GPBExtensionDescriptor *extension in [renderer extensionsCurrentlySet]) {
        id value = [renderer getExtension:extension];
        if (![value isKindOfClass:[NSData class]]) continue;
        if (!rydDataHas(value, RYDReelLikeButtonID) && !rydDataHas(value, RYDReelDislikeButtonID) && !rydDataHas(value, RYDVideoLikeButtonID) && !rydDataHas(value, RYDVideoDislikeButtonID)) continue;
        if (bytes) *bytes = value;
        return extension;
    }
    return nil;
}

static void rydWriteElementCount(YTIElementRenderer *renderer, NSString *videoId, NSString *count) {
    if (count.length == 0 || ![renderer respondsToSelector:@selector(extensionsCurrentlySet)]) {
        return;
    }
    NSData *current = nil;
    GPBExtensionDescriptor *extension = rydElementBytesExtension(renderer, &current);
    if (!extension) {
        return;
    }
    NSData *original = objc_getAssociatedObject(renderer, RYDElementBytesKey);
    if (!original && !rydDataHas(current, RYDReelDislikeButtonID)) {
        original = current;
        objc_setAssociatedObject(renderer, RYDElementBytesKey, original, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!original) {
        return;
    }
    NSString *entityId = nil;
    NSData *patched = rydElementWithDislike(original, videoId, count, &entityId);
    if (patched == original || (!rydDataHas(patched, RYDReelDislikeButtonID) && !rydDataHas(patched, RYDVideoDislikeButtonID))) {
        return;
    }
    [renderer setExtension:extension value:patched];
}

static void rydRefreshOverlay(YTReelWatchPlaybackOverlayView *overlay, NSString *videoId, NSString *count) {
    YTIElementRenderer *player = nil;
    YTIElementRenderer *actionBar = nil;
    @try {
        player = [overlay valueForKey:@"_playerOverlayElementRenderer"];
    } @catch (id ex) {}
    @try {
        actionBar = [overlay valueForKey:@"_actionBarElementRenderer"];
    } @catch (id ex) {}
    if (player) rydWriteElementCount(player, videoId, count);
    if (actionBar && actionBar != player) rydWriteElementCount(actionBar, videoId, count);
    rydActiveVideoId = videoId;
    if (player && [overlay respondsToSelector:@selector(setPlayerOverlayElementRenderer:)]) {
        YTIElementRenderer *updated = [player copy];
        if (updated) [overlay setPlayerOverlayElementRenderer:updated];
    }
    if (actionBar && actionBar != player && [overlay respondsToSelector:@selector(setActionBarElementRenderer:)]) {
        YTIElementRenderer *updated = [actionBar copy];
        if (updated) [overlay setActionBarElementRenderer:updated];
    }
    rydActiveVideoId = nil;
}

static void layoutActionBar(YTReelWatchPlaybackOverlayView *self) {
    if (!TweakEnabled() || self.didGetVote) return;
    NSString *videoId = rydOverlayVideoId(self);
    if (videoId.length == 0) return;
    if (shortsElementCount(self, videoId)) return;
    self.didGetVote = YES;
    YTReelWatchPlaybackOverlayView *overlay = self;
    getVoteAndModifyButtons(videoId, -1, nil, ^(NSString *dislikeCount, NSNumber *dislikeNumber) {
        rydStoreCount(videoId, dislikeCount);
        rydRefreshOverlay(overlay, videoId, dislikeCount);
    });
}

static NSMapTable *rydRenderers(void) {
    static NSMapTable *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = [NSMapTable strongToWeakObjectsMapTable];
    });
    return table;
}

static NSMapTable *rydViews(void) {
    static NSMapTable *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = [NSMapTable weakToWeakObjectsMapTable];
    });
    return table;
}

static NSMutableSet<NSString *> *rydFetching(void) {
    static NSMutableSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSMutableSet set];
    });
    return set;
}

static void rydAttach(id renderer, UIView *view) {
    if (!renderer || !view) return;
    @synchronized (rydViews()) {
        [rydViews() setObject:view forKey:renderer];
    }
}

static NSMapTable *rydRenderNextCells(void) {
    static NSMapTable *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = [NSMapTable strongToWeakObjectsMapTable];
    });
    return table;
}

static NSMutableDictionary<NSString *, NSData *> *rydRenderNextBytes(void) {
    static NSMutableDictionary *bytes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        bytes = [NSMutableDictionary new];
    });
    return bytes;
}

static void rydFetch(NSString *videoId);

static void rydReloadRenderNext(NSString *videoId, NSString *count) {
    id cell = nil;
    NSData *original = nil;
    @synchronized (rydRenderNextCells()) {
        cell = [rydRenderNextCells() objectForKey:videoId];
    }
    @synchronized (rydRenderNextBytes()) {
        original = rydRenderNextBytes()[videoId];
    }
    if (!cell || !original) return;
    NSData *patched = rydPatchedElementData(original, videoId, count, NULL);
    id processor = nil;
    @try {
        processor = [cell valueForKey:@"_processor"];
    } @catch (id ex) {}
    if (![processor respondsToSelector:@selector(updateElementData:withSize:)]) return;
    CGSize size = ((ASDisplayNode *)cell).calculatedSize;
    if (size.width < 1) size = ((ASDisplayNode *)cell).bounds.size;
    if (size.width < 1) size = CGSizeMake(320, 1);
    [(ELMNNodeTreeProcessor *)processor updateElementData:patched withSize:size];
}

static NSData *rydRenderNextData(NSData *data, NSString **entityId) {
    if (!TweakEnabled() || ![data isKindOfClass:[NSData class]]) return data;
    NSData *patched = rydPatchedElementData(data, nil, nil, entityId);
    return patched ?: data;
}

static id rydFinishRenderNext(id cell, NSString *entityId, NSData *original) {
    if (!entityId.length || !cell || !original) return cell;
    @synchronized (rydRenderNextCells()) {
        [rydRenderNextCells() setObject:cell forKey:entityId];
    }
    @synchronized (rydRenderNextBytes()) {
        rydRenderNextBytes()[entityId] = original;
    }
    rydFetch(entityId);
    return cell;
}

static void rydReload(NSString *videoId, NSString *count) {
    YTIElementRenderer *renderer = nil;
    UIView *view = nil;
    @synchronized (rydRenderers()) {
        renderer = [rydRenderers() objectForKey:videoId];
    }
    @synchronized (rydViews()) {
        view = [rydViews() objectForKey:renderer];
    }
    if (renderer) rydWriteElementCount(renderer, videoId, count);
    rydReloadRenderNext(videoId, count);
    RYDReloadWatchCell(renderer);
    // The component view skips the rebuild when the renderer pointer is unchanged.
    YTIElementRenderer *updated = [renderer copy];
    if (updated) {
        @synchronized (rydRenderers()) {
            [rydRenderers() setObject:updated forKey:videoId];
        }
        renderer = updated;
    }
    if ([view isKindOfClass:%c(YTReelElementAsyncComponentView)])
        [(YTReelElementAsyncComponentView *)view updateElementRenderer:renderer];
}

static void rydFetch(NSString *videoId) {
    if (videoId.length == 0 || rydCountForVideo(videoId)) return;
    @synchronized (rydFetching()) {
        if ([rydFetching() containsObject:videoId]) return;
        [rydFetching() addObject:videoId];
    }
    getVoteAndModifyButtons(videoId, -1, nil, ^(NSString *dislikeCount, NSNumber *dislikeNumber) {
        rydStoreCount(videoId, dislikeCount);
        rydReload(videoId, dislikeCount);
    });
}

%hook ELMNCellNode

- (id)initWithElementData:(NSData *)data context:(id)context {
    NSString *entityId = nil;
    NSData *original = [data isKindOfClass:[NSData class]] ? data : nil;
    data = rydRenderNextData(data, &entityId);
    return rydFinishRenderNext(%orig, entityId, original);
}

- (id)initWithElementData:(NSData *)data services:(id)services context:(id)context {
    NSString *entityId = nil;
    NSData *original = [data isKindOfClass:[NSData class]] ? data : nil;
    data = rydRenderNextData(data, &entityId);
    return rydFinishRenderNext(%orig, entityId, original);
}

%end

%hook YTIElementRenderer

- (NSData *)elementData {
    NSData *data = %orig;
    if (!TweakEnabled()) return data;
    NSString *entityId = nil;
    NSData *patched = rydPatchedElementData(data, rydActiveVideoId, rydCountForVideo(rydActiveVideoId), &entityId);
    if (entityId.length) {
        @synchronized (rydRenderers()) {
            [rydRenderers() setObject:self forKey:entityId];
        }
        rydFetch(entityId);
    }
    return patched;
}

%end

%hook YTReelWatchPlaybackOverlayView

%property (assign, nonatomic) BOOL didGetVote;

- (void)layoutSubviews {
    %orig;
    layoutActionBar(self);
}

- (void)layoutActionBar {
    %orig;
    layoutActionBar(self);
}

%end

%hook YTReelElementAsyncComponentView

- (void)updateElementRenderer:(id)renderer {
    rydAttach(renderer, self);
    %orig;
}

- (void)updateElementRenderer:(id)renderer asyncUpdateOnLoad:(id)load {
    rydAttach(renderer, self);
    %orig;
}

- (void)updateElementRenderer:(id)renderer withParentResponder:(id)responder asyncUpdateOnLoad:(id)load {
    rydAttach(renderer, self);
    %orig;
}

%end

%hook YTReelWatchPlaybackOverlayViewSub

%property (assign, nonatomic) BOOL didGetVote;

- (void)layoutSubviews {
    %orig;
    layoutActionBar((YTReelWatchPlaybackOverlayView *)self);
}

- (void)layoutActionBar {
    %orig;
    layoutActionBar((YTReelWatchPlaybackOverlayView *)self);
}

%end
