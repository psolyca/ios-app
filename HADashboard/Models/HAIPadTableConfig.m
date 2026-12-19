#import "HAIPadTableConfig.h"
#import "HAEntity.h"
#import <math.h>

static NSDictionary *Dict(id v) { return [v isKindOfClass:[NSDictionary class]] ? v : @{}; }
static NSArray *Array(id v) { return [v isKindOfClass:[NSArray class]] ? v : @[]; }
static NSString *Str(id v) { return [v isKindOfClass:[NSString class]] ? v : nil; }
static NSNumber *Num(id v) { return [v isKindOfClass:[NSNumber class]] && isfinite([v doubleValue]) ? v : nil; }
static NSDictionary *Spec(id entity, NSString *unit, NSNumber *tariff) {
    if (!Str(entity).length) return @{};
    NSMutableDictionary *s = [@{@"entity": entity} mutableCopy];
    if (unit.length) s[@"unit"] = unit;
    if (tariff) s[@"tariff"] = tariff;
    return s;
}
static NSDictionary *GenericSpec(NSDictionary *cell, NSString *prefix) {
    NSString *(^key)(NSString *) = ^NSString *(NSString *k) { return [prefix stringByAppendingString:k]; };
    NSMutableDictionary *s = [Spec(cell[key(@"entity")], Str(cell[key(@"unit")]), nil) mutableCopy];
    if (s.count == 0) return s;
    if (Str(cell[key(@"unit_label")])) s[@"unit_label"] = cell[key(@"unit_label")];
    if (Str(cell[key(@"color")])) s[@"color"] = cell[key(@"color")];
    if (Num(cell[key(@"decimals")])) s[@"decimals"] = cell[key(@"decimals")];
    return s;
}
@implementation HAIPadTableConfig
+ (BOOL)supportsType:(NSString *)type {
    return [type isEqualToString:@"custom:ipad-table"] || [type isEqualToString:@"custom:ipad-expenses"];
}
+ (NSDictionary *)normalizeCard:(NSDictionary *)card {
    card = Dict(card);
    NSDictionary *appearance = Dict(card[@"appearance"]);
    NSMutableDictionary *a = [@{@"decimals": @0, @"show_resource_names": @YES, @"horizontal_dividers": @YES, @"vertical_dividers": @YES, @"icon_size": @36, @"value_font_size": @30, @"unit_font_size": @15, @"value_color": @"#FFFFFF", @"cost_color": @"#86EFAC"} mutableCopy];
    for (NSString *k in a.allKeys) {
        id v = appearance[k];
        if (([a[k] isKindOfClass:[NSNumber class]] && Num(v)) || ([a[k] isKindOfClass:[NSString class]] && Str(v))) a[k] = v;
    }
    NSMutableArray *headers = [NSMutableArray array];
    NSMutableArray *rows = [NSMutableArray array];
    if ([card[@"type"] isEqual:@"custom:ipad-expenses"]) {
        if (!Num(appearance[@"show_resource_names"])) a[@"show_resource_names"] = @NO;
        NSArray *labels = Array(card[@"headers"]);
        [headers addObjectsFromArray:@[labels.count > 0 && Str(labels[0]) ? labels[0] : @"Сегодня", labels.count > 1 && Str(labels[1]) ? labels[1] : @"За месяц"]];
        NSMutableArray *electric = [NSMutableArray array], *gas = [NSMutableArray array], *total = [NSMutableArray array];
        for (NSString *period in @[@"today", @"month"]) {
            NSDictionary *d = Dict(card[period]);
            NSDictionary *ev = Spec(d[@"electricity"], @"kWh", nil);
            NSDictionary *gv = Spec(d[@"gas"], @"m³", nil);
            NSNumber *et = Num(card[@"electricity_tariff"]), *gt = Num(card[@"gas_tariff"]);
            NSDictionary *ec = Str(d[@"electricity_cost"]).length ? Spec(d[@"electricity_cost"], @"₽", nil) : (et ? Spec(d[@"electricity"], @"kWh", et) : @{});
            NSDictionary *gc = Str(d[@"gas_cost"]).length ? Spec(d[@"gas_cost"], @"₽", nil) : (gt ? Spec(d[@"gas"], @"m³", gt) : @{});
            NSDictionary *tc = Str(d[@"total"]).length ? Spec(d[@"total"], @"₽", nil) : @{@"sum": @[ec, gc], @"unit": @"₽"};
            NSMutableDictionary *e = [ev mutableCopy], *g = [gv mutableCopy];
            if (e.count) e[@"unit_label"] = @"кВт·ч";
            NSMutableDictionary *eCost = [ec mutableCopy], *gCost = [gc mutableCopy], *tCost = [tc mutableCopy];
            eCost[@"color"] = a[@"cost_color"]; gCost[@"color"] = a[@"cost_color"]; tCost[@"color"] = a[@"cost_color"];
            [electric addObject:@{@"value": e, @"secondary": eCost}];
            [gas addObject:@{@"value": g, @"secondary": gCost}];
            [total addObject:@{@"value": tCost}];
        }
        [rows addObjectsFromArray:@[
            @{@"name": @"Электричество", @"icon": Str(appearance[@"electricity_icon"]) ?: @"mdi:flash", @"icon_color": Str(appearance[@"electricity_icon_color"]) ?: @"#FBBF24", @"cells": electric},
            @{@"name": @"Газ", @"icon": Str(appearance[@"gas_icon"]) ?: @"mdi:fire", @"icon_color": Str(appearance[@"gas_icon_color"]) ?: @"#FB923C", @"cells": gas},
            @{@"name": Str(card[@"total_label"]) ?: @"Итого", @"always_name": @YES, @"cells": total}
        ]];
    } else {
        for (id v in Array(card[@"headers"])) {
            if (headers.count == 4) break;
            if (Str(v)) [headers addObject:v];
        }
        for (id raw in Array(card[@"rows"])) {
            if (rows.count == 12) break;
            NSDictionary *r = Dict(raw);
            NSMutableArray *cells = [NSMutableArray array];
            for (id item in Array(r[@"cells"])) {
                if (cells.count == headers.count) break;
                NSDictionary *c = Str(item) ? @{@"entity": item} : Dict(item);
                [cells addObject:@{@"value": GenericSpec(c, @""), @"secondary": GenericSpec(c, @"secondary_")}];
            }
            if (!cells.count) continue;
            [rows addObject:@{@"name": Str(r[@"name"]) ?: @"", @"icon": Str(r[@"icon"]) ?: @"", @"icon_color": Str(r[@"icon_color"]) ?: @"#FFFFFF", @"cells": cells}];
        }
    }
    return @{@"title": Str(card[@"title"]) ?: @"", @"headers": headers, @"rows": rows, @"appearance": a};
}
+ (void)collect:(NSDictionary *)spec ids:(NSMutableOrderedSet *)ids {
    NSString *eid = Str(spec[@"entity"]);
    if (eid.length) [ids addObject:eid];
    for (NSDictionary *part in Array(spec[@"sum"])) [self collect:Dict(part) ids:ids];
}
+ (NSArray<NSString *> *)entityIds:(NSDictionary *)config {
    NSMutableOrderedSet *ids = [NSMutableOrderedSet orderedSet];
    for (NSDictionary *row in Array(config[@"rows"])) for (NSDictionary *cell in Array(row[@"cells"])) {
        [self collect:Dict(cell[@"value"]) ids:ids]; [self collect:Dict(cell[@"secondary"]) ids:ids];
    }
    return ids.array;
}
+ (NSNumber *)numberForSpec:(NSDictionary *)spec entities:(NSDictionary<NSString *,HAEntity *> *)entities {
    NSArray *sum = Array(spec[@"sum"]);
    if (sum.count) {
        double result = 0;
        for (NSDictionary *part in sum) {
            NSNumber *n = [self numberForSpec:Dict(part) entities:entities];
            if (!n) return nil;
            result += n.doubleValue;
        }
        return isfinite(result) ? @(result) : nil;
    }
    HAEntity *e = entities[Str(spec[@"entity"]) ?: @""];
    if (!e || !e.isAvailable || !e.state.length) return nil;
    NSScanner *scanner = [NSScanner scannerWithString:e.state];
    double v = 0;
    if (![scanner scanDouble:&v] || !scanner.isAtEnd || !isfinite(v)) return nil;
    NSString *from = e.unitOfMeasurement ?: @"";
    NSString *to = Str(spec[@"unit"]);
    if (to.length && ![from isEqualToString:to]) {
        if ([to isEqualToString:@"kWh"] && ([from isEqualToString:@"Wh"] || [from isEqualToString:@"Вт·ч"])) v /= 1000.0;
        else if ([to isEqualToString:@"Wh"] && [from isEqualToString:@"kWh"]) v *= 1000.0;
        else if ([to isEqualToString:@"kWh"] && [from isEqualToString:@"MWh"]) v *= 1000.0;
        else if ([to isEqualToString:@"kWh"] && ([from isEqualToString:@"кВт·ч"] || [from isEqualToString:@"кВт⋅ч"])) {}
        else if ([to isEqualToString:@"kWh"] || [to isEqualToString:@"Wh"] || [to isEqualToString:@"m³"]) {
            if (![to isEqualToString:@"m³"] || ![from isEqualToString:@"м³"]) return nil;
        }
    }
    NSNumber *tariff = Num(spec[@"tariff"]);
    if (tariff) v *= tariff.doubleValue;
    return isfinite(v) ? @(v) : nil;
}
+ (NSString *)textForSpec:(NSDictionary *)spec entities:(NSDictionary<NSString *,HAEntity *> *)entities decimals:(NSInteger)decimals {
    NSNumber *n = [self numberForSpec:spec entities:entities];
    if (!n) {
        HAEntity *e = entities[Str(spec[@"entity"]) ?: @""];
        if (e.isAvailable && e.state.length && !spec[@"unit"] && !spec[@"tariff"]) return e.state;
        return @"—";
    }
    NSNumberFormatter *f = [[NSNumberFormatter alloc] init];
    f.numberStyle = NSNumberFormatterDecimalStyle;
    NSInteger places = MAX(0, MIN(4, [(Num(spec[@"decimals"]) ?: @(decimals)) integerValue]));
    f.maximumFractionDigits = places;
    f.minimumFractionDigits = places;
    return [f stringFromNumber:n] ?: @"—";
}
+ (NSString *)unitForSpec:(NSDictionary *)spec entities:(NSDictionary<NSString *,HAEntity *> *)entities {
    if (Num(spec[@"tariff"])) return @"₽";
    return Str(spec[@"unit_label"]) ?: Str(spec[@"unit"]) ?: [entities[Str(spec[@"entity"]) ?: @""] unitOfMeasurement] ?: @"";
}
@end
