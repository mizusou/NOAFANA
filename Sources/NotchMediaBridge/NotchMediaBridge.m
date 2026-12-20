#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "NotchMediaBridge.h"

typedef void (*MRRegisterFn)(dispatch_queue_t);
typedef void (*MRUnregisterFn)(void);
typedef void (*MRGetInfoFn)(dispatch_queue_t, void (^)(NSDictionary *));
typedef void (*MRGetIsPlayingFn)(dispatch_queue_t, void (^)(Boolean));
typedef void (*MRGetClientFn)(dispatch_queue_t, void (^)(id));
typedef void (*MRGetSupportedCommandsFn)(dispatch_queue_t, void (^)(CFArrayRef));
typedef Boolean (*MRSendCommandFn)(uint32_t, CFDictionaryRef);
typedef void (*MRSetElapsedFn)(double);

static void *gMRHandle = NULL;
static MRRegisterFn gRegisterFn = NULL;
static MRUnregisterFn gUnregisterFn = NULL;
static MRGetInfoFn gGetInfoFn = NULL;
static MRGetIsPlayingFn gGetIsPlayingFn = NULL;
static MRGetClientFn gGetClientFn = NULL;
static MRGetSupportedCommandsFn gGetSupportedCommandsFn = NULL;
static MRSendCommandFn gSendCommandFn = NULL;
static MRSetElapsedFn gSetElapsedFn = NULL;

static NSUInteger gLastArtworkSignature = 0;
static BOOL gLastKnownPlaying = NO;
static BOOL gHasLastKnownPlaying = NO;
static NSString *gLastBundleID = nil;
static NSString *gLastPayload = nil;
static dispatch_block_t gPendingFetchBlock = NULL;

static void LoadMediaRemote(void) {
    gMRHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    if (!gMRHandle) return;

    gRegisterFn = (MRRegisterFn)dlsym(gMRHandle, "MRMediaRemoteRegisterForNowPlayingNotifications");
    gUnregisterFn = (MRUnregisterFn)dlsym(gMRHandle, "MRMediaRemoteUnregisterForNowPlayingNotifications");
    gGetInfoFn = (MRGetInfoFn)dlsym(gMRHandle, "MRMediaRemoteGetNowPlayingInfo");
    gGetIsPlayingFn = (MRGetIsPlayingFn)dlsym(gMRHandle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    gGetClientFn = (MRGetClientFn)dlsym(gMRHandle, "MRMediaRemoteGetNowPlayingClient");
    gGetSupportedCommandsFn = (MRGetSupportedCommandsFn)dlsym(gMRHandle, "MRMediaRemoteGetSupportedCommands");
    gSendCommandFn = (MRSendCommandFn)dlsym(gMRHandle, "MRMediaRemoteSendCommand");
    gSetElapsedFn = (MRSetElapsedFn)dlsym(gMRHandle, "MRMediaRemoteSetElapsedTime");
}

static NSData *DownsampleArtworkData(NSData *rawData) {
    if (rawData.length == 0) return nil;
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)rawData, NULL);
    if (!src) return rawData;

    NSDictionary *opts = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @160
    };
    CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(src);
    if (!thumb) return rawData;

    NSMutableData *outData = [NSMutableData data];
    CGImageDestinationRef dst = CGImageDestinationCreateWithData(
        (__bridge CFMutableDataRef)outData,
        CFSTR("public.jpeg"),
        1,
        NULL
    );
    if (!dst) {
        CGImageRelease(thumb);
        return rawData;
    }
    NSDictionary *writeOpts = @{ (id)kCGImageDestinationLossyCompressionQuality: @0.86 };
    CGImageDestinationAddImage(dst, thumb, (__bridge CFDictionaryRef)writeOpts);
    BOOL ok = CGImageDestinationFinalize(dst);
    CFRelease(dst);
    CGImageRelease(thumb);

    return (ok && outData.length > 0) ? outData : rawData;
}

static void EmitJSON(NSDictionary *dict) {
    NSError *err = nil;
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:dict options:0 error:&err];
    if (!jsonData || err) return;
    NSString *jsonStr = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
    if (!jsonStr) return;

    if (gLastPayload && [gLastPayload isEqualToString:jsonStr]) {
        return;
    }
    gLastPayload = jsonStr;
    fwrite(jsonData.bytes, 1, jsonData.length, stdout);
    fwrite("\n", 1, 1, stdout);
    fflush(stdout);
}

static void FetchAndEmitNowPlaying(void) {
    if (!gGetInfoFn) return;

    dispatch_group_t group = dispatch_group_create();
    __block NSDictionary *fetchedInfo = nil;
    __block NSInteger fetchedShuffleMode = 0;
    __block NSInteger fetchedRepeatMode = 0;

    if (gGetIsPlayingFn) {
        dispatch_group_enter(group);
        gGetIsPlayingFn(dispatch_get_main_queue(), ^(Boolean playing) {
            gLastKnownPlaying = (playing != 0);
            gHasLastKnownPlaying = YES;
            dispatch_group_leave(group);
        });
    }

    if (gGetClientFn) {
        dispatch_group_enter(group);
        gGetClientFn(dispatch_get_main_queue(), ^(id client) {
            if (client && [client respondsToSelector:@selector(bundleIdentifier)]) {
                NSString *bid = [client performSelector:@selector(bundleIdentifier)];
                if ([bid isKindOfClass:[NSString class]] && bid.length > 0) {
                    gLastBundleID = bid;
                }
            }
            dispatch_group_leave(group);
        });
    }

    if (gGetSupportedCommandsFn) {
        dispatch_group_enter(group);
        gGetSupportedCommandsFn(dispatch_get_main_queue(), ^(CFArrayRef cmdsRef) {
            NSArray *cmds = (__bridge NSArray *)cmdsRef;
            for (id cmdInfo in cmds) {
                if (![cmdInfo respondsToSelector:@selector(command)] ||
                    ![cmdInfo respondsToSelector:@selector(options)]) {
                    continue;
                }
                BOOL enabled = YES;
                if ([cmdInfo respondsToSelector:@selector(isEnabled)]) {
                    enabled = ((BOOL (*)(id, SEL))objc_msgSend)(cmdInfo, @selector(isEnabled));
                }
                if (!enabled) continue;

                unsigned int cmd = ((unsigned int (*)(id, SEL))objc_msgSend)(cmdInfo, @selector(command));
                NSDictionary *opts = [cmdInfo performSelector:@selector(options)];
                if (![opts isKindOfClass:[NSDictionary class]]) continue;

                if (cmd == 6 || cmd == 26) {
                    NSNumber *val = opts[@"kMRMediaRemoteCommandInfoShuffleMode"];
                    if ([val isKindOfClass:[NSNumber class]]) {
                        fetchedShuffleMode = val.integerValue;
                    }
                } else if (cmd == 7 || cmd == 25) {
                    NSNumber *val = opts[@"kMRMediaRemoteCommandInfoRepeatMode"];
                    if ([val isKindOfClass:[NSNumber class]]) {
                        fetchedRepeatMode = val.integerValue;
                    }
                }
            }
            dispatch_group_leave(group);
        });
    }

    dispatch_group_enter(group);
    gGetInfoFn(dispatch_get_main_queue(), ^(NSDictionary *info) {
        fetchedInfo = info;
        dispatch_group_leave(group);
    });

    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        NSDictionary *info = fetchedInfo;
        if (!info || info.count == 0) {
            gLastArtworkSignature = 0;
            EmitJSON(@{ @"empty": @YES });
            return;
        }

        NSString *title = [info[@"kMRMediaRemoteNowPlayingInfoTitle"] description] ?: @"";
        NSString *artist = [info[@"kMRMediaRemoteNowPlayingInfoArtist"] description] ?: @"";
        NSString *album = [info[@"kMRMediaRemoteNowPlayingInfoAlbum"] description] ?: @"";
        title = [title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        artist = [artist stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        album = [album stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

        if (title.length == 0 && artist.length == 0) {
            gLastArtworkSignature = 0;
            EmitJSON(@{ @"empty": @YES });
            return;
        }

        NSNumber *durationNum = info[@"kMRMediaRemoteNowPlayingInfoDuration"];
        NSNumber *elapsedNum = info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"];
        NSNumber *rateNum = info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"];
        NSDate *timestamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];

        double duration = [durationNum isKindOfClass:[NSNumber class]] ? durationNum.doubleValue : 0.0;
        double elapsed = [elapsedNum isKindOfClass:[NSNumber class]] ? elapsedNum.doubleValue : 0.0;
        double rate = [rateNum isKindOfClass:[NSNumber class]] ? rateNum.doubleValue : 0.0;
        double ts = [timestamp isKindOfClass:[NSDate class]] ? timestamp.timeIntervalSince1970 : [[NSDate date] timeIntervalSince1970];

        BOOL isPlaying = rateNum ? (rate > 0.01) : (gHasLastKnownPlaying ? gLastKnownPlaying : NO);

        if (fetchedShuffleMode == 0) {
            NSNumber *infoShuffle = info[@"kMRMediaRemoteNowPlayingInfoShuffleMode"];
            if ([infoShuffle isKindOfClass:[NSNumber class]]) {
                fetchedShuffleMode = infoShuffle.integerValue;
            }
        }
        if (fetchedRepeatMode == 0) {
            NSNumber *infoRepeat = info[@"kMRMediaRemoteNowPlayingInfoRepeatMode"];
            if ([infoRepeat isKindOfClass:[NSNumber class]]) {
                fetchedRepeatMode = infoRepeat.integerValue;
            }
        }

        NSMutableDictionary *payload = [NSMutableDictionary dictionaryWithDictionary:@{
            @"empty": @NO,
            @"title": title,
            @"artist": artist,
            @"album": album,
            @"duration": @(duration),
            @"elapsedTime": @(elapsed),
            @"playbackRate": @(rate),
            @"timestamp": @(ts),
            @"isPlaying": @(isPlaying),
            @"shuffleMode": @(fetchedShuffleMode),
            @"repeatMode": @(fetchedRepeatMode)
        }];

        if (gLastBundleID.length > 0) {
            payload[@"bundleIdentifier"] = gLastBundleID;
        }

        NSData *artworkData = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
        if ([artworkData isKindOfClass:[NSData class]] && artworkData.length > 0) {
            NSUInteger len = artworkData.length;
            const uint8_t *bytes = (const uint8_t *)artworkData.bytes;
            NSUInteger sig = len * 1315423911u;
            NSUInteger step = MAX((NSUInteger)1, len / 16);
            for (NSUInteger i = 0; i < len; i += step) {
                sig = (sig * 33) ^ bytes[i];
            }
            payload[@"artworkHash"] = @((long long)sig);

            if (sig != gLastArtworkSignature) {
                gLastArtworkSignature = sig;
                NSData *small = DownsampleArtworkData(artworkData);
                if (small.length > 0) {
                    payload[@"artworkBase64"] = [small base64EncodedStringWithOptions:0];
                }
            }
        } else {
            gLastArtworkSignature = 0;
            payload[@"artworkHash"] = @0;
        }

        EmitJSON(payload);
    });
}

static void HandleCommandLine(NSString *cmd) {
    NSString *trimmed = [cmd stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return;

    if ([trimmed isEqualToString:@"toggle"]) {
        if (gSendCommandFn) gSendCommandFn(2, NULL);
    } else if ([trimmed isEqualToString:@"play"]) {
        if (gSendCommandFn) gSendCommandFn(0, NULL);
    } else if ([trimmed isEqualToString:@"pause"]) {
        if (gSendCommandFn) gSendCommandFn(1, NULL);
    } else if ([trimmed isEqualToString:@"next"]) {
        if (gSendCommandFn) gSendCommandFn(4, NULL);
    } else if ([trimmed isEqualToString:@"prev"]) {
        if (gSendCommandFn) gSendCommandFn(5, NULL);
    } else if ([trimmed isEqualToString:@"shuffle"]) {
        if (gSendCommandFn) gSendCommandFn(6, NULL);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            FetchAndEmitNowPlaying();
        });
    } else if ([trimmed isEqualToString:@"repeat"]) {
        if (gSendCommandFn) gSendCommandFn(7, NULL);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            FetchAndEmitNowPlaying();
        });
    } else if ([trimmed hasPrefix:@"seek:"]) {
        double target = [[trimmed substringFromIndex:5] doubleValue];
        if (gSetElapsedFn) gSetElapsedFn(MAX(0.0, target));
    } else if ([trimmed isEqualToString:@"refresh"]) {
        FetchAndEmitNowPlaying();
    } else if ([trimmed isEqualToString:@"quit"]) {
        if (gUnregisterFn) gUnregisterFn();
        exit(0);
    }
}

static void ScheduleDebouncedFetch(void) {
    if (gPendingFetchBlock) {
        dispatch_block_cancel(gPendingFetchBlock);
        gPendingFetchBlock = NULL;
    }
    gPendingFetchBlock = dispatch_block_create(0, ^{
        gPendingFetchBlock = NULL;
        FetchAndEmitNowPlaying();
    });
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.04 * NSEC_PER_SEC)),
        dispatch_get_main_queue(),
        gPendingFetchBlock
    );
}

void notch_media_bridge_run(void) {
    @autoreleasepool {
        LoadMediaRemote();
        if (gRegisterFn) {
            gRegisterFn(dispatch_get_main_queue());
        }

        NSArray<NSString *> *symbolNames = @[
            @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
            @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
            @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
            @"kMRMediaRemoteSupportedCommandsDidChangeNotification"
        ];

        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        for (NSString *sym in symbolNames) {
            NSString *notifName = sym;
            if (gMRHandle) {
                CFStringRef *ptr = (CFStringRef *)dlsym(gMRHandle, sym.UTF8String);
                if (ptr && *ptr) {
                    notifName = (__bridge NSString *)(*ptr);
                }
            }
            [center addObserverForName:notifName object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification * _Nonnull note) {
                ScheduleDebouncedFetch();
            }];
        }

        // Listen to stdin commands without polling; exit immediately on EOF.
        NSFileHandle *stdinHandle = [NSFileHandle fileHandleWithStandardInput];
        NSMutableData *lineBuffer = [NSMutableData data];
        stdinHandle.readabilityHandler = ^(NSFileHandle *handle) {
            NSData *chunk = handle.availableData;
            if (chunk.length == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (gUnregisterFn) gUnregisterFn();
                    exit(0);
                });
                return;
            }
            [lineBuffer appendData:chunk];
            while (YES) {
                NSRange newlineRange = [lineBuffer rangeOfData:[NSData dataWithBytes:"\n" length:1]
                                                       options:0
                                                         range:NSMakeRange(0, lineBuffer.length)];
                if (newlineRange.location == NSNotFound) break;
                NSData *lineData = [lineBuffer subdataWithRange:NSMakeRange(0, newlineRange.location)];
                [lineBuffer replaceBytesInRange:NSMakeRange(0, newlineRange.location + 1) withBytes:NULL length:0];
                NSString *line = [[NSString alloc] initWithData:lineData encoding:NSUTF8StringEncoding];
                if (line) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        HandleCommandLine(line);
                    });
                }
            }
        };

        dispatch_async(dispatch_get_main_queue(), ^{
            FetchAndEmitNowPlaying();
        });

        [[NSRunLoop mainRunLoop] run];
    }
}
