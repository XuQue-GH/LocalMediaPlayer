#import "VPAlbum.h"

@implementation VPAlbum

- (nullable instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (!self) { return nil; }

    id albumID = dictionary[@"id"];
    id name = dictionary[@"name"];
    id videoKeys = dictionary[@"videoKeys"];
    id createdAt = dictionary[@"createdAt"];

    if (![albumID isKindOfClass:[NSString class]] || [albumID length] == 0) { return nil; }
    if (![name isKindOfClass:[NSString class]] || [name length] == 0) { return nil; }
    if (videoKeys && ![videoKeys isKindOfClass:[NSArray class]]) { return nil; }
    if (createdAt && ![createdAt isKindOfClass:[NSDate class]]) { return nil; }

    _albumID = [(NSString *)albumID copy];
    _name = [(NSString *)name copy];

    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (id key in (NSArray *)videoKeys) {
        if ([key isKindOfClass:[NSString class]] && [key length] > 0) {
            [keys addObject:[(NSString *)key copy]];
        }
    }
    _videoKeys = [keys copy];
    id coverKey = dictionary[@"coverKey"];
    _coverKey = ([coverKey isKindOfClass:[NSString class]] && [coverKey length] > 0)
        ? [(NSString *)coverKey copy] : nil;
    id coverTime = dictionary[@"coverTime"];
    _coverTime = [coverTime isKindOfClass:[NSNumber class]] ? [coverTime doubleValue] : -1;
    _createdAt = (NSDate *)createdAt ?: [NSDate date];
    return self;
}

- (void)updateName:(NSString *)name {
    if (name.length == 0) { return; }
    _name = [name copy];
}

- (NSDictionary *)dictionaryRepresentation {
    NSMutableDictionary *dict = [@{
        @"id": self.albumID,
        @"name": self.name,
        @"videoKeys": self.videoKeys,
        @"createdAt": self.createdAt
    } mutableCopy];
    if (self.coverKey) {
        dict[@"coverKey"] = self.coverKey;
        dict[@"coverTime"] = @(self.coverTime);
    }
    return [dict copy];
}

@end
