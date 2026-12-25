#import "MAAssetCatalogIconRepair.h"

#import <dlfcn.h>
#import <objc/runtime.h>

NSErrorDomain const MAAssetCatalogIconRepairErrorDomain = @"MAAssetCatalogIconRepairErrorDomain";

typedef struct {
    unsigned short identifier;
    unsigned short value;
} renditionkeytoken;

typedef struct {
    unsigned int magic;
    unsigned int reserved;
    unsigned int num_attribs;
    unsigned int attribs[1];
} renditionkeyfmt;

typedef void (*FillCARFn)(int16_t *outKey, const renditionkeytoken *inKey, const renditionkeyfmt *fmt);

@protocol MACoreUIAssetStorage <NSObject>
- (nullable instancetype)initWithPath:(NSString *)path forWriting:(BOOL)forWriting;
- (nullable const renditionkeyfmt *)keyFormat;
- (void)enumerateKeysAndObjectsUsingBlock:(void (^)(renditionkeytoken *keyList, NSData *csi))block;
- (void)removeAssetForKey:(const void *)key withLength:(NSUInteger)length;
- (BOOL)writeToDiskAndCompact:(BOOL)compact;
@end

static NSString *MADefaultErrorDescription(MAAssetCatalogIconRepairError code, NSString *_Nullable path) {
    NSString *fileName = path.lastPathComponent.length > 0 ? path.lastPathComponent : @"Assets.car";
    switch (code) {
        case MAAssetCatalogIconRepairErrorCoreUIUnavailable:
            return @"CoreUI private asset catalog support is unavailable on this macOS version.";
        case MAAssetCatalogIconRepairErrorOpenFailed:
            return [NSString stringWithFormat:@"Failed to open asset catalog '%@' for repair.", fileName];
        case MAAssetCatalogIconRepairErrorWriteFailed:
            return [NSString stringWithFormat:@"Failed to write repaired asset catalog '%@'.", fileName];
    }
    return [NSString stringWithFormat:@"Asset catalog repair failed for '%@'.", fileName];
}

static NSError *MAMakeError(MAAssetCatalogIconRepairError code, NSString *_Nullable path, NSString *_Nullable detail) {
    NSString *description = detail.length > 0 ? detail : MADefaultErrorDescription(code, path);
    return [NSError errorWithDomain:MAAssetCatalogIconRepairErrorDomain
                               code:code
                           userInfo:@{
                               NSFilePathErrorKey: path ?: @"",
                               NSLocalizedDescriptionKey: description
                           }];
}

static BOOL MACSIContainsName(NSData *csi, NSString *name) {
    if (csi.length == 0 || name.length == 0) {
        return NO;
    }
    NSData *needle = [name dataUsingEncoding:NSUTF8StringEncoding];
    return [csi rangeOfData:needle options:0 range:NSMakeRange(0, csi.length)].location != NSNotFound;
}

@implementation MAAssetCatalogIconRepair

+ (NSArray<NSString *> *)targetRenditionNames {
    return @[@"AppIcon_1024_dark.png", @"AppIcon_1024_tinted.png"];
}

+ (nullable NSArray<NSString *> *)removeTargetRenditionsInCatalogAtPath:(NSString *)path
                                                                  error:(NSError *_Nullable *_Nullable)error {
    if (path.length == 0) {
        if (error) {
            *error = MAMakeError(MAAssetCatalogIconRepairErrorOpenFailed, path, nil);
        }
        return nil;
    }

    static dispatch_once_t onceToken;
    static void *coreUIHandle = NULL;
    static FillCARFn fill = NULL;
    dispatch_once(&onceToken, ^{
        coreUIHandle = dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW);
        if (coreUIHandle) {
            fill = (FillCARFn)dlsym(coreUIHandle, "CUIFillCARKeyArrayForRenditionKey");
        }
    });

    Class storageClass = NSClassFromString(@"CUIMutableCommonAssetStorage");
    if (!coreUIHandle || !fill || !storageClass) {
        if (error) {
            *error = MAMakeError(MAAssetCatalogIconRepairErrorCoreUIUnavailable, path, nil);
        }
        return nil;
    }

    SEL initSel = @selector(initWithPath:forWriting:);
    SEL keyFormatSel = @selector(keyFormat);
    SEL enumSel = @selector(enumerateKeysAndObjectsUsingBlock:);
    SEL removeSel = @selector(removeAssetForKey:withLength:);
    SEL writeSel = @selector(writeToDiskAndCompact:);

    if (![storageClass instancesRespondToSelector:initSel] ||
        ![storageClass instancesRespondToSelector:keyFormatSel] ||
        ![storageClass instancesRespondToSelector:enumSel] ||
        ![storageClass instancesRespondToSelector:removeSel] ||
        ![storageClass instancesRespondToSelector:writeSel]) {
        if (error) {
            *error = MAMakeError(
                MAAssetCatalogIconRepairErrorCoreUIUnavailable,
                path,
                @"Required CoreUI mutable storage selectors are unavailable."
            );
        }
        return nil;
    }

    BOOL writing = NO;
    @try {
        id<MACoreUIAssetStorage> store = [(id<MACoreUIAssetStorage>)[storageClass alloc] initWithPath:path
                                                                                           forWriting:YES];
        if (!store) {
            if (error) {
                *error = MAMakeError(MAAssetCatalogIconRepairErrorOpenFailed, path, nil);
            }
            return nil;
        }

        if (![store respondsToSelector:keyFormatSel] ||
            ![store respondsToSelector:enumSel] ||
            ![store respondsToSelector:removeSel] ||
            ![store respondsToSelector:writeSel]) {
            if (error) {
                *error = MAMakeError(
                    MAAssetCatalogIconRepairErrorCoreUIUnavailable,
                    path,
                    @"CoreUI storage instance does not respond to required selectors."
                );
            }
            return nil;
        }

        const renditionkeyfmt *fmt = [store keyFormat];
        if (!fmt || fmt->num_attribs == 0 || fmt->num_attribs > 32) {
            if (error) {
                *error = MAMakeError(MAAssetCatalogIconRepairErrorOpenFailed, path, nil);
            }
            return nil;
        }

        NSArray<NSString *> *targets = [self targetRenditionNames];
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        NSMutableArray<NSData *> *keys = [NSMutableArray array];
        NSUInteger keyLength = (NSUInteger)fmt->num_attribs * sizeof(int16_t);

        [store enumerateKeysAndObjectsUsingBlock:^(renditionkeytoken *keyList, NSData *csi) {
            if (!keyList || csi.length == 0) {
                return;
            }
            NSString *found = nil;
            for (NSString *name in targets) {
                if (MACSIContainsName(csi, name)) {
                    found = name;
                    break;
                }
            }
            if (!found) {
                return;
            }
            int16_t carKey[32] = {0};
            fill(carKey, keyList, fmt);
            [names addObject:found];
            [keys addObject:[NSData dataWithBytes:carKey length:keyLength]];
        }];

        if (names.count == 0) {
            return @[];
        }

        for (NSData *key in keys) {
            [store removeAssetForKey:key.bytes withLength:key.length];
        }

        writing = YES;
        BOOL wrote = [store writeToDiskAndCompact:YES];
        if (!wrote) {
            if (error) {
                *error = MAMakeError(MAAssetCatalogIconRepairErrorWriteFailed, path, nil);
            }
            return nil;
        }
        return [names copy];
    } @catch (NSException *ex) {
        NSString *detail = ex.reason.length > 0
            ? [NSString stringWithFormat:@"CoreUI exception (%@): %@", ex.name ?: @"NSException", ex.reason]
            : [NSString stringWithFormat:@"CoreUI exception (%@).", ex.name ?: @"NSException"];
        if (error) {
            *error = MAMakeError(
                writing ? MAAssetCatalogIconRepairErrorWriteFailed : MAAssetCatalogIconRepairErrorOpenFailed,
                path,
                detail
            );
        }
        return nil;
    }
}

@end
