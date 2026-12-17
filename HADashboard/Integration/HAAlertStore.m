#import "HAAlertStore.h"
#include <math.h>

static NSString *HAAlertString(id value, NSUInteger maximum) {
    if (![value isKindOfClass:[NSString class]] || [value length] == 0 || [value length] > maximum) return nil;
    return value;
}
static NSString *HAAlertChoice(id value, NSArray *choices, NSString *fallback) {
    return [choices containsObject:value ?: @""] ? value : fallback;
}
static NSNumber *HAAlertNumber(id value, double minimum, double maximum, double fallback) {
    if (![value isKindOfClass:[NSNumber class]] || !isfinite([value doubleValue])) return @(fallback);
    return @(MAX(minimum, MIN(maximum, [value doubleValue])));
}
static BOOL HAAlertBool(id value, BOOL fallback) {
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : fallback;
}
static NSInteger HAAlertRank(NSDictionary *item) {
    return [@[@"normal", @"important", @"critical"] indexOfObject:item[@"severity"]];
}
static NSDictionary *HAAlertNormalize(NSDictionary *data, NSDate *now) {
    if (![data isKindOfClass:[NSDictionary class]]) return nil;
    NSString *identifier = HAAlertString(data[@"id"], 128);
    NSString *message = HAAlertString(data[@"message"], 2048);
    if (!identifier || !message) return nil;
    NSDictionary *allowed = @{@"severity":@[@"normal",@"important",@"critical"], @"style":@[@"banner",@"fullscreen",@"history"],
        @"dismiss":@[@"timeout",@"manual",@"ha",@"either"], @"sound":@[@"silent",@"once",@"repeat"],
        @"tone":@[@"preferred",@"chime",@"alarm",@"custom_warning",@"custom_critical"]};
    for (NSString *key in allowed) if (data[key] && ![allowed[key] containsObject:data[key]]) return nil;
    for (NSString *key in @[@"wake", @"ack_event", @"seconds", @"repeat_seconds"])
        if (data[key] && ![data[key] isKindOfClass:[NSNumber class]]) return nil;
    NSString *severity = HAAlertChoice(data[@"severity"], @[@"normal", @"important", @"critical"], @"normal");
    BOOL normal = [severity isEqual:@"normal"];
    NSString *style = HAAlertChoice(data[@"style"], @[@"banner", @"fullscreen", @"history"], normal ? @"banner" : @"fullscreen");
    NSString *dismiss = HAAlertChoice(data[@"dismiss"], @[@"timeout", @"manual", @"ha", @"either"], normal ? @"timeout" : @"manual");
    NSString *sound = HAAlertChoice(data[@"sound"], @[@"silent", @"once", @"repeat"], [severity isEqual:@"critical"] ? @"repeat" : @"once");
    if (normal && [sound isEqual:@"repeat"]) sound = @"once";
    if ([style isEqual:@"history"]) sound = @"silent";
    NSString *tone = HAAlertChoice(data[@"tone"], @[@"preferred", @"chime", @"alarm", @"custom_warning", @"custom_critical"], @"preferred");
    return @{@"id":identifier, @"title":HAAlertString(data[@"title"], 180) ?: @"",
        @"message":message, @"severity":severity, @"style":style, @"dismiss":dismiss,
        @"sound":sound, @"tone":tone, @"wake":@(HAAlertBool(data[@"wake"], !normal) && ![style isEqual:@"history"]),
        @"ack_event":@(HAAlertBool(data[@"ack_event"], NO)),
        @"seconds":HAAlertNumber(data[@"seconds"], 3, 86400, 10),
        @"repeat_seconds":HAAlertNumber(data[@"repeat_seconds"], 5, 600, 20),
        @"created":now, @"muted":@NO, @"played":@NO};
}
@interface HAAlertStore ()
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *items;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *journal;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *outbox;
@end
@implementation HAAlertStore
- (instancetype)initWithState:(NSDictionary *)state now:(NSDate *)now {
    if ((self = [super init])) {
        _items = [NSMutableArray array]; _journal = [NSMutableArray array]; _outbox = [NSMutableArray array];
        if (![state isKindOfClass:[NSDictionary class]]) return self;
        for (NSString *key in @[@"active", @"history"]) {
            NSArray *records = state[key];
            if (![records isKindOfClass:[NSArray class]]) continue;
            NSMutableArray *target = [key isEqual:@"active"] ? _items : _journal;
            for (id record in records) {
                if (target.count >= 64) break;
                NSMutableDictionary *item = [HAAlertNormalize(record, now) mutableCopy];
                if (!item) continue;
                if ([record[@"created"] isKindOfClass:[NSDate class]]) item[@"created"] = record[@"created"];
                if ([record[@"expires"] isKindOfClass:[NSDate class]]) item[@"expires"] = record[@"expires"];
                item[@"muted"] = @(HAAlertBool(record[@"muted"], NO));
                item[@"played"] = @(HAAlertBool(record[@"played"], NO));
                if ([record[@"result"] isKindOfClass:[NSString class]]) item[@"result"] = record[@"result"];
                [target addObject:item];
            }
        }
        NSArray *pending = state[@"pending"];
        if ([pending isKindOfClass:[NSArray class]]) for (id entry in pending) {
            if (_outbox.count >= 64) break;
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSString *identifier = HAAlertString(entry[@"id"], 128), *eventID = HAAlertString(entry[@"event_id"], 128);
            if (identifier && eventID) [_outbox addObject:@{@"id":identifier, @"event_id":eventID}];
        }
        [self expireAt:now];
    }
    return self;
}
- (NSArray *)active { return [self.items copy]; }
- (NSArray *)history { return [self.journal copy]; }
- (NSArray *)pendingAcknowledgements { return [self.outbox copy]; }
- (NSDictionary *)state { return @{@"active":self.active, @"history":self.history, @"pending":self.pendingAcknowledgements}; }
- (NSUInteger)indexForID:(NSString *)identifier {
    return [self.items indexOfObjectPassingTest:^BOOL(NSDictionary *item, NSUInteger idx, BOOL *stop) {
        return [item[@"id"] isEqual:identifier];
    }];
}
- (void)archive:(NSDictionary *)item result:(NSString *)result {
    NSMutableDictionary *entry = [item mutableCopy]; entry[@"result"] = result;
    [self.journal insertObject:entry atIndex:0];
    if (self.journal.count > 64) [self.journal removeLastObject];
}
- (BOOL)upsert:(NSDictionary *)data now:(NSDate *)now {
    NSMutableDictionary *item = [HAAlertNormalize(data, now) mutableCopy];
    if (!item) return NO;
    NSString *identifier = item[@"id"];
    // Acknowledged occurrence IDs remain acknowledged across snapshot resends.
    for (NSDictionary *entry in self.journal) if ([entry[@"id"] isEqual:identifier] &&
        ([entry[@"result"] isEqual:@"ack"] || [entry[@"result"] isEqual:@"timeout"] || [entry[@"result"] isEqual:@"history"])) return NO;
    NSUInteger index = [self indexForID:identifier];
    if (index != NSNotFound) {
        NSDictionary *old = self.items[index];
        item[@"created"] = old[@"created"]; item[@"muted"] = old[@"muted"]; item[@"played"] = old[@"played"];
        if ([item[@"dismiss"] isEqual:@"timeout"]) {
            item[@"expires"] = [old[@"dismiss"] isEqual:@"timeout"] && [old[@"seconds"] isEqual:item[@"seconds"]] && old[@"expires"] ?
                old[@"expires"] : [now dateByAddingTimeInterval:[item[@"seconds"] doubleValue]];
        }
        if ([old isEqual:item]) return NO;
    } else if ([item[@"dismiss"] isEqual:@"timeout"]) {
        item[@"expires"] = [now dateByAddingTimeInterval:[item[@"seconds"] doubleValue]];
    }
    if ([item[@"style"] isEqual:@"history"]) {
        if (index != NSNotFound) [self.items removeObjectAtIndex:index];
        [self archive:item result:@"history"]; return YES;
    }
    if (index != NSNotFound) self.items[index] = item;
    else {
        if (self.items.count >= 32) {
            // Evict the oldest lowest-priority item only when incoming rank is strictly greater.
            NSUInteger victim = 0;
            for (NSUInteger i = 1; i < self.items.count; i++) if (HAAlertRank(self.items[i]) < HAAlertRank(self.items[victim])) victim = i;
            if (HAAlertRank(item) <= HAAlertRank(self.items[victim])) return NO;
            [self archive:self.items[victim] result:@"overflow"]; [self.items removeObjectAtIndex:victim];
        }
        [self.items addObject:item];
    }
    return YES;
}
- (BOOL)applyCommand:(NSString *)command data:(NSDictionary *)data now:(NSDate *)now {
    if (![data isKindOfClass:[NSDictionary class]]) return NO;
    if ([command isEqual:@"command_panel_show"] || [command isEqual:@"command_panel_update"]) return [self upsert:data now:now];
    if ([command isEqual:@"command_panel_dismiss"]) {
        NSString *identifier = HAAlertString(data[@"id"], 128);
        NSUInteger index = [self indexForID:identifier];
        if (!identifier || index == NSNotFound) return NO;
        [self archive:self.items[index] result:@"ha"]; [self.items removeObjectAtIndex:index]; return YES;
    }
    if ([command isEqual:@"command_panel_clear"]) {
        for (NSDictionary *item in self.items) [self archive:item result:@"ha"];
        [self.items removeAllObjects]; return YES;
    }
    if ([command isEqual:@"command_panel_sync"]) {
        NSArray *records = data[@"items"];
        if (![records isKindOfClass:[NSArray class]] || records.count > 32) return NO;
        NSMutableSet *identifiers = [NSMutableSet set];
        // Validate the entire snapshot before changing anything.
        for (id record in records) {
            NSDictionary *normalized = HAAlertNormalize(record, now);
            if (!normalized || [identifiers containsObject:normalized[@"id"]]) return NO;
            [identifiers addObject:normalized[@"id"]];
        }
        for (NSDictionary *item in self.active) if (![identifiers containsObject:item[@"id"]]) {
            [self archive:item result:@"ha"]; [self.items removeObject:item];
        }
        for (NSDictionary *record in records) [self upsert:record now:now];
        return YES;
    }
    return NO;
}
- (NSDictionary *)visibleAlert {
    NSDictionary *best = nil;
    for (NSDictionary *item in self.items) if (!best || HAAlertRank(item) > HAAlertRank(best)) best = item;
    return best;
}
- (BOOL)acknowledge:(NSString *)identifier now:(NSDate *)now {
    NSUInteger index = [self indexForID:identifier];
    if (index == NSNotFound) return NO;
    NSDictionary *item = self.items[index];
    if (![@[@"manual", @"either"] containsObject:item[@"dismiss"]]) return NO;
    if ([item[@"ack_event"] boolValue]) {
        if (self.outbox.count >= 64) return NO; // Do not discard an acknowledgement silently.
        [self.outbox addObject:@{@"id":identifier, @"event_id":[[NSUUID UUID] UUIDString]}];
    }
    [self archive:item result:@"ack"]; [self.items removeObjectAtIndex:index]; return YES;
}
- (void)markPlayed:(NSString *)identifier {
    NSUInteger index = [self indexForID:identifier]; if (index == NSNotFound) return;
    NSMutableDictionary *item = [self.items[index] mutableCopy]; item[@"played"] = @YES; self.items[index] = item;
}
- (BOOL)mute:(NSString *)identifier {
    NSUInteger index = [self indexForID:identifier]; if (index == NSNotFound) return NO;
    NSMutableDictionary *item = [self.items[index] mutableCopy]; item[@"muted"] = @YES; self.items[index] = item; return YES;
}
- (BOOL)expireAt:(NSDate *)now {
    BOOL changed = NO;
    for (NSDictionary *item in self.active) if (item[@"expires"] && [item[@"expires"] compare:now] != NSOrderedDescending) {
        [self archive:item result:@"timeout"]; [self.items removeObject:item]; changed = YES;
    }
    return changed;
}
- (void)removeAcknowledgement:(NSString *)eventID {
    for (NSDictionary *entry in self.pendingAcknowledgements) if ([entry[@"event_id"] isEqual:eventID]) [self.outbox removeObject:entry];
}
@end
