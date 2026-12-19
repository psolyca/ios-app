#import "HAWeatherEntityCell.h"
#import "HAStrings.h"
#import "HADateUtils.h"
#import "HAEntity.h"
#import "HADashboardConfig.h"
#import "HATheme.h"
#import "HAIconMapper.h"
#import "HAConnectionManager.h"
#import "HAWeatherHelper.h"
#import "HAEntityDisplayHelper.h"

/// Height for the top section: name + condition symbol + temp + details
static const CGFloat kTopContentHeight = 90.0;
/// Gap between top content and forecast strip
static const CGFloat kForecastGap = 6.0;
/// Per-row height for forecast (24pt row + 2pt gap)
static const CGFloat kForecastRowHeight = 26.0;
static const CGFloat kForecastStripHeight = 80.0;

static BOOL HAWeatherHorizontal(NSDictionary *props) {
    return [props[@"forecast_layout"] isEqual:@"horizontal"];
}

static CGFloat HAWeatherFont(id value, CGFloat fallback, CGFloat low, CGFloat high) {
    return [value isKindOfClass:[NSNumber class]] ? MAX(low, MIN(high, [value doubleValue])) : fallback;
}

static NSString *HAWeatherTemperature(NSNumber *value, NSString *unit, BOOL whole) {
    if (![value isKindOfClass:[NSNumber class]]) return @"—";
    double n = value.doubleValue;
    if (!isfinite(n)) return @"—";
    double multiplier = whole ? 1.0 : 10.0;
    n = round(n * multiplier) / multiplier;
    if (n == 0) n = 0; // normalize negative zero
    return [NSString stringWithFormat:@"%@%@", [HAEntityDisplayHelper formattedNumberString:n decimals:whole ? 0 : 1], unit ?: @"°"];
}

static NSString *HAWeatherUnit(id raw) {
    if (![raw isKindOfClass:[NSString class]] || ![raw length]) return @"";
    if ([[HAStrings activeLanguageCode] hasPrefix:@"ru"]) {
        NSDictionary *units = @{@"km/h": @"км/ч", @"m/s": @"м/с", @"mph": @"миль/ч", @"hPa": @"гПа", @"mmHg": @"мм рт. ст.", @"kPa": @"кПа", @"Pa": @"Па", @"km": @"км", @"m": @"м", @"mm": @"мм", @"in": @"дюйм"};
        raw = units[raw] ?: raw;
    }
    return [@" " stringByAppendingString:raw];
}

static NSString *HAWeatherBearing(NSString *bearing) {
    if (!bearing || ![[HAStrings activeLanguageCode] hasPrefix:@"ru"]) return bearing;
    NSDictionary *directions = @{@"N": @"С", @"NE": @"СВ", @"E": @"В", @"SE": @"ЮВ", @"S": @"Ю", @"SW": @"ЮЗ", @"W": @"З", @"NW": @"СЗ"};
    return directions[bearing] ?: bearing;
}
/// Bottom padding below forecast
static const CGFloat kBottomPadding = 10.0;
/// Number of forecast rows when forecast_slots isn't configured
static const NSInteger kDefaultForecastRows = 5;
/// forecast_slots is clamped to this range so a bad config value can't blow
/// out the cell height or produce a degenerate 0-row forecast.
static const NSInteger kMinForecastRows = 1;
static const NSInteger kMaxForecastRows = 10;

static NSInteger HAWeatherForecastRowsFromCustomProperties(NSDictionary *customProperties) {
    NSNumber *slots = customProperties[@"forecast_slots"];
    if (![slots isKindOfClass:[NSNumber class]]) return kDefaultForecastRows;
    NSInteger rows = slots.integerValue;
    return MAX(kMinForecastRows, MIN(kMaxForecastRows, rows));
}

/// show_current/show_forecast both default to true in HA. Mirrors
/// hui-weather-forecast-card.ts: the card never renders fully blank, so the
/// current-conditions section is forced on when the forecast section isn't
/// shown, even if show_current was itself explicitly false
/// (`weather = !forecast || show_current !== false`).
static void HAWeatherSectionsFromCustomProperties(NSDictionary *customProperties, BOOL *showCurrentOut, BOOL *showForecastOut) {
    NSNumber *showCurrentNum = customProperties[@"show_current"];
    NSNumber *showForecastNum = customProperties[@"show_forecast"];
    BOOL showForecastConfig = [showForecastNum isKindOfClass:[NSNumber class]] ? showForecastNum.boolValue : YES;
    BOOL showCurrentConfig = [showCurrentNum isKindOfClass:[NSNumber class]] ? showCurrentNum.boolValue : YES;
    if (showForecastOut) *showForecastOut = showForecastConfig;
    if (showCurrentOut) *showCurrentOut = showCurrentConfig || !showForecastConfig;
}

@interface HAWeatherEntityCell ()
@property (nonatomic, strong) UILabel *conditionSymbol;
@property (nonatomic, strong) UILabel *tempLabel;
@property (nonatomic, strong) UILabel *detailsLabel;
@property (nonatomic, strong) UIView *forecastContainer;
// Exactly one of these two is active at a time (toggled in
// -configureWithEntity:configItem:), never both — see the comment on
// -setupSubviews for why this is two constraints instead of one mutable one.
@property (nonatomic, strong) NSLayoutConstraint *forecastTopWhenCurrentShown;
@property (nonatomic, strong) NSLayoutConstraint *forecastTopWhenCurrentHidden;
@property (nonatomic, strong) NSLayoutConstraint *forecastHeightConstraint;
@property (nonatomic, assign) BOOL forecastSectionEnabled;
@property (nonatomic, assign) NSInteger forecastSlots;
@property (nonatomic, copy) NSString *forecastType;
@property (nonatomic, copy) NSString *secondaryInfoAttribute;
@property (nonatomic, assign) BOOL roundTemperature;
@property (nonatomic, assign) BOOL horizontalForecast;
@property (nonatomic, assign) CGFloat forecastIconSize;
@property (nonatomic, assign) CGFloat forecastFontSize;
@property (nonatomic, copy) NSArray *detailAttributes;
@property (nonatomic, copy) NSString *forecastEntityId;
@property (nonatomic, strong) NSTimeZone *forecastTimeZone;
@property (nonatomic, copy) NSString *forecastRequestKey;
@property (nonatomic, strong) NSDate *forecastRequestDate;
@property (nonatomic, copy) NSArray *cachedForecast;
@property (nonatomic, assign) BOOL forecastInFlight;
@end

@implementation HAWeatherEntityCell

+ (CGFloat)preferredHeight {
    return [self preferredHeightForConfigItem:nil];
}

+ (CGFloat)preferredHeightForConfigItem:(HADashboardConfigItem *)configItem {
    NSDictionary *props = configItem.customProperties;
    BOOL showCurrent, showForecast;
    HAWeatherSectionsFromCustomProperties(props, &showCurrent, &showForecast);
    NSInteger forecastRows = HAWeatherForecastRowsFromCustomProperties(props);

    CGFloat height = kBottomPadding;
    // Current conditions (which include the name, as in HA) or, for a
    // forecast-only card, just the top padding above the forecast rows.
    height += showCurrent ? kTopContentHeight : kBottomPadding;
    if (showForecast) {
        if (showCurrent) height += kForecastGap;
        height += HAWeatherHorizontal(props) ? kForecastStripHeight : kForecastRowHeight * forecastRows;
    }
    return height;
}

#pragma mark - Setup

- (void)setupSubviews {
    [super setupSubviews];
    self.stateLabel.hidden = YES;

    CGFloat padding = 10.0;

    // Large weather symbol
    self.conditionSymbol = [[UILabel alloc] init];
    self.conditionSymbol.font = [UIFont systemFontOfSize:36];
    self.conditionSymbol.textAlignment = NSTextAlignmentCenter;
    self.conditionSymbol.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:self.conditionSymbol];

    // Temperature
    self.tempLabel = [[UILabel alloc] init];
    self.tempLabel.font = [UIFont monospacedDigitSystemFontOfSize:28 weight:UIFontWeightLight];
    self.tempLabel.textColor = [HATheme primaryTextColor];
    self.tempLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:self.tempLabel];

    // Details: humidity, wind, pressure
    self.detailsLabel = [[UILabel alloc] init];
    self.detailsLabel.font = [UIFont systemFontOfSize:11];
    self.detailsLabel.textColor = [HATheme secondaryTextColor];
    self.detailsLabel.numberOfLines = 2;
    self.detailsLabel.lineBreakMode = NSLineBreakByWordWrapping;
    self.detailsLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:self.detailsLabel];

    // Forecast container
    self.forecastContainer = [[UIView alloc] init];
    self.forecastContainer.translatesAutoresizingMaskIntoConstraints = NO;
    self.forecastContainer.clipsToBounds = YES;
    [self.contentView addSubview:self.forecastContainer];

    // Symbol: left side, below name. Deliberately NOT wrapped in a
    // fixed-height "current conditions" container: these three labels'
    // combined height is only ever an ESTIMATE (kTopContentHeight, used by
    // +preferredHeightForConfigItem:), never an Auto Layout requirement —
    // forcing a hard height here previously fought with the (also required)
    // nameLabel-above / forecastContainer-below constraints whenever the
    // estimate didn't exactly match reality, and Auto Layout resolved that
    // conflict by collapsing nameLabel's own height to 0 (GitHub #20 code
    // review). Leaving this organic, like before #20, means any shortfall is
    // instead absorbed by the forecast rows running tight against the
    // bottom — exactly this cell's pre-#20 behavior.
    [NSLayoutConstraint activateConstraints:@[
        [self.conditionSymbol.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:padding],
        [self.conditionSymbol.topAnchor constraintEqualToAnchor:self.nameLabel.bottomAnchor constant:2],
    ]];

    // Temp: right of symbol
    [NSLayoutConstraint activateConstraints:@[
        [self.tempLabel.leadingAnchor constraintEqualToAnchor:self.conditionSymbol.trailingAnchor constant:8],
        [self.tempLabel.centerYAnchor constraintEqualToAnchor:self.conditionSymbol.centerYAnchor],
    ]];

    // Details: below condition symbol, single line
    [NSLayoutConstraint activateConstraints:@[
        [self.detailsLabel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:padding],
        [self.detailsLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-padding],
        [self.detailsLabel.topAnchor constraintEqualToAnchor:self.conditionSymbol.bottomAnchor constant:4],
    ]];

    // Forecast container: below the current-conditions labels, pinned
    // leading/trailing/bottom. Two alternate top constraints, toggled by
    // -configureWithEntity:configItem: (never both active): one anchored to
    // detailsLabel (current conditions shown — organic, ">=" so a taller
    // current-conditions block just tightens the gap instead of conflicting)
    // and one anchored to the top padding (current conditions hidden: HA's
    // forecast-only card has no name either, and anchoring below the hidden
    // name label pushed the last forecast row out of the card).
    self.forecastTopWhenCurrentShown = [self.forecastContainer.topAnchor constraintGreaterThanOrEqualToAnchor:self.detailsLabel.bottomAnchor constant:kForecastGap];
    self.forecastTopWhenCurrentHidden = [self.forecastContainer.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:kBottomPadding];
    self.forecastTopWhenCurrentHidden.active = NO; // default: current conditions shown

    self.forecastHeightConstraint = [self.forecastContainer.heightAnchor constraintEqualToConstant:kForecastRowHeight * kDefaultForecastRows];
    [NSLayoutConstraint activateConstraints:@[
        [self.forecastContainer.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:padding],
        [self.forecastContainer.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-padding],
        self.forecastTopWhenCurrentShown,
        [self.forecastContainer.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-kBottomPadding],
        self.forecastHeightConstraint,
    ]];
}

#pragma mark - Configure

- (void)configureWithEntity:(HAEntity *)entity configItem:(HADashboardConfigItem *)configItem {
    [super configureWithEntity:entity configItem:configItem];

    NSDictionary *props = configItem.customProperties;
    BOOL showCurrent, showForecast;
    HAWeatherSectionsFromCustomProperties(props, &showCurrent, &showForecast);

    self.forecastSectionEnabled = showForecast;
    self.forecastSlots = HAWeatherForecastRowsFromCustomProperties(props);
    self.horizontalForecast = HAWeatherHorizontal(props);
    if (self.horizontalForecast) self.forecastSlots = MIN(6, self.forecastSlots);
    self.forecastIconSize = HAWeatherFont(props[@"forecast_icon_size"], 26, 12, 34);
    self.forecastFontSize = HAWeatherFont(props[@"forecast_font_size"], 14, 9, 20);
    self.tempLabel.font = [UIFont monospacedDigitSystemFontOfSize:HAWeatherFont(props[@"temperature_font_size"], 32, 18, 46) weight:UIFontWeightMedium];
    self.forecastEntityId = [props[@"forecast_entity"] isKindOfClass:[NSString class]] ? props[@"forecast_entity"] : nil;
    self.forecastTimeZone = [props[@"time_zone"] isKindOfClass:[NSString class]] ? [NSTimeZone timeZoneWithName:props[@"time_zone"]] : nil;
    self.detailAttributes = [props[@"detail_attributes"] isKindOfClass:[NSArray class]] ? props[@"detail_attributes"] : @[@"humidity", @"wind_speed", @"pressure"];
    self.forecastType = [props[@"forecast_type"] isKindOfClass:[NSString class]] ? props[@"forecast_type"] : nil;
    self.secondaryInfoAttribute = [props[@"secondary_info_attribute"] isKindOfClass:[NSString class]] ? props[@"secondary_info_attribute"] : nil;
    NSNumber *roundTemperatureNum = props[@"round_temperature"];
    // Default true: the cell has always rendered whole-degree temperatures;
    // round_temperature: false is the only way to opt into one decimal place.
    self.roundTemperature = [roundTemperatureNum isKindOfClass:[NSNumber class]] ? roundTemperatureNum.boolValue : YES;

    self.conditionSymbol.hidden = !showCurrent;
    self.tempLabel.hidden = !showCurrent;
    self.detailsLabel.hidden = !showCurrent;
    self.nameLabel.hidden = !showCurrent;
    self.forecastTopWhenCurrentShown.active = showCurrent;
    self.forecastTopWhenCurrentHidden.active = !showCurrent;

    if (!showForecast) {
        for (UIView *v in self.forecastContainer.subviews) [v removeFromSuperview];
        self.forecastHeightConstraint.constant = 0;
    } else {
        // Provisional height until the forecast fetch completes and
        // -renderForecast: tightens it to the actual row count.
        self.forecastHeightConstraint.constant = self.horizontalForecast ? kForecastStripHeight : kForecastRowHeight * self.forecastSlots;
    }

    NSString *condition = [entity weatherCondition];
    self.conditionSymbol.text = [HAEntity symbolForWeatherCondition:condition];

    NSNumber *temp = [entity weatherTemperature];
    NSString *unit = [entity weatherTemperatureUnit];
    if (temp) {
        self.tempLabel.text = HAWeatherTemperature(temp, unit, self.roundTemperature);
    } else {
        self.tempLabel.text = HALocalizedString(@"cell.weather.no_value", @"Temperature label fallback in the weather cell, shown when no temperature is available.");
    }

    // Build details string. When secondary_info_attribute is configured,
    // HA shows only that single attribute next to the temperature instead of
    // this cell's default "show everything available" summary line.
    NSArray<NSString *> *details;
    if (self.secondaryInfoAttribute.length > 0) {
        NSString *single = [self detailStringForAttribute:self.secondaryInfoAttribute entity:entity];
        details = single ? @[single] : @[];
    } else {
        details = [self defaultDetailStringsForEntity:entity];
    }
    self.detailsLabel.text = [details componentsJoinedByString:@"  ·  "];

    // Background tint based on condition
    if ([condition isEqualToString:@"sunny"] || [condition isEqualToString:@"clear-night"]) {
        self.contentView.backgroundColor = [HATheme onTintColor];
    } else if ([condition hasPrefix:@"rain"] || [condition isEqualToString:@"pouring"]) {
        self.contentView.backgroundColor = [HATheme coolTintColor];
    } else if ([condition hasPrefix:@"snow"]) {
        self.contentView.backgroundColor = [HATheme coolTintColor];
    } else {
        self.contentView.backgroundColor = [HATheme cellBackgroundColor];
    }

    // Fetch and render forecast (skipped entirely when show_forecast: false)
    if (entity && showForecast) {
        [self fetchForecastForEntity:entity];
    }
}

#pragma mark - Detail Attribute Formatting

// Note: HA's secondary_info_attribute also accepts "temperature" and
// "apparent_temperature" (WEATHER_TEMPERATURE_ATTRIBUTES in the frontend's
// data/weather.ts) — this cell doesn't have an existing localized label for
// either (unlike "Dew:", which was already hardcoded here), so they're left
// unsupported rather than inventing new user-visible strings outside the
// localization pipeline. dew_point, the one temperature-like attribute this
// cell already displayed, is still supported below.

- (NSString *)detailStringForAttribute:(NSString *)attribute entity:(HAEntity *)entity {

    if ([attribute isEqualToString:@"humidity"]) {
        NSNumber *humidity = [entity weatherHumidity];
        return humidity ? [NSString stringWithFormat:@"%@: %.0f%%", HALocalizedString(@"cell.weather.humidity", @"Humidity label"), humidity.doubleValue] : nil;
    }
    if ([attribute isEqualToString:@"wind_speed"]) {
        NSNumber *wind = [entity weatherWindSpeed];
        if (!wind) return nil;
        NSString *bearing = HAWeatherBearing([entity weatherWindBearing]);
        NSString *value = [NSString stringWithFormat:@"%@: %.0f%@", HALocalizedString(@"cell.weather.wind", @"Wind label"), wind.doubleValue, HAWeatherUnit(entity.attributes[@"wind_speed_unit"])];
        return bearing.length ? [NSString stringWithFormat:@"%@ %@", value, bearing] : value;
    }
    if ([attribute isEqualToString:@"pressure"]) {
        NSNumber *pressure = [entity weatherPressure];
        return pressure ? [NSString stringWithFormat:@"%@: %.0f%@", HALocalizedString(@"cell.weather.pressure", @"Pressure label"), pressure.doubleValue, HAWeatherUnit(entity.attributes[@"pressure_unit"])] : nil;
    }
    if ([attribute isEqualToString:@"visibility"]) {
        NSNumber *visibility = HAAttrNumber(entity.attributes, @"visibility");
        return visibility ? [NSString stringWithFormat:@"%@: %.0f%@", HALocalizedString(@"cell.weather.visibility", @"Visibility label"), visibility.doubleValue, HAWeatherUnit(entity.attributes[@"visibility_unit"])] : nil;
    }
    if ([attribute isEqualToString:@"uv_index"]) {
        NSNumber *uvIndex = HAAttrNumber(entity.attributes, @"uv_index");
        return uvIndex ? [NSString stringWithFormat:@"%@: %.0f", HALocalizedString(@"cell.weather.uv", @"UV index label"), uvIndex.doubleValue] : nil;
    }
    if ([attribute isEqualToString:@"precipitation"]) {
        NSNumber *precipitation = HAAttrNumber(entity.attributes, @"precipitation");
        return precipitation ? [NSString stringWithFormat:@"%@: %.1f%@", HALocalizedString(@"cell.weather.precipitation", @"Precipitation label"), precipitation.doubleValue, HAWeatherUnit(entity.attributes[@"precipitation_unit"])] : nil;
    }
    if ([attribute isEqualToString:@"dew_point"]) {
        NSNumber *dewPoint = HAAttrNumber(entity.attributes, @"dew_point");
        return dewPoint ? [NSString stringWithFormat:@"%@: %@", HALocalizedString(@"cell.weather.dew", @"Dew point label"), HAWeatherTemperature(dewPoint, entity.weatherTemperatureUnit, self.roundTemperature)] : nil;
    }
    if ([attribute isEqualToString:@"cloud_coverage"]) {
        NSNumber *cloudCoverage = HAAttrNumber(entity.attributes, @"cloud_coverage");
        return cloudCoverage ? [NSString stringWithFormat:@"%@: %.0f%%", HALocalizedString(@"cell.weather.cloud", @"Cloud coverage label"), cloudCoverage.doubleValue] : nil;
    }
    return nil;
}

- (NSArray<NSString *> *)defaultDetailStringsForEntity:(HAEntity *)entity {
    NSMutableArray *details = [NSMutableArray array];
    for (id attribute in self.detailAttributes) {
        if (![attribute isKindOfClass:[NSString class]]) continue;
        NSString *value = [self detailStringForAttribute:attribute entity:entity];
        if (value) [details addObject:value];
    }
    return details;
}

#pragma mark - Forecast Fetch

- (void)fetchForecastForEntity:(HAEntity *)entity {
    HAEntity *source = self.forecastEntityId.length ? [[HAConnectionManager sharedManager] entityForId:self.forecastEntityId] : entity;
    if (!source) {
        [self renderForecast:@[] entity:entity];
        return;
    }
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@", entity.entityId, source.entityId, self.forecastType ?: @"daily"];
    if (![self.forecastRequestKey isEqualToString:key]) {
        self.forecastRequestKey = key;
        self.forecastRequestDate = nil;
        self.cachedForecast = nil;
        self.forecastInFlight = NO;
        for (UIView *view in self.forecastContainer.subviews) [view removeFromSuperview];
    }
    if (self.cachedForecast) [self renderForecast:self.cachedForecast entity:source];
    NSTimeInterval refresh = self.cachedForecast.count ? 300 : 60;
    if (self.forecastInFlight || (self.forecastRequestDate && -[self.forecastRequestDate timeIntervalSinceNow] < refresh)) return;
    self.forecastRequestDate = [NSDate date];
    self.forecastInFlight = YES;
    __weak typeof(self) weakSelf = self;
    [HAWeatherHelper fetchForecastForEntity:source forecastType:self.forecastType completion:^(NSArray *forecast, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || ![strongSelf.forecastRequestKey isEqualToString:key]) return;
        strongSelf.forecastInFlight = NO;
        if (!strongSelf.forecastSectionEnabled) return;
        if (forecast.count || !strongSelf.cachedForecast.count) strongSelf.cachedForecast = forecast ?: @[];
        [strongSelf renderForecast:strongSelf.cachedForecast entity:source];
    }];
}

#pragma mark - Forecast Rendering

- (UILabel *)forecastLabel:(NSString *)text font:(UIFont *)font color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = font;
    label.textColor = color;
    label.textAlignment = NSTextAlignmentCenter;
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.6;
    return label;
}

- (void)renderForecast:(NSArray *)forecast entity:(HAEntity *)entity {
    for (UIView *view in self.forecastContainer.subviews) [view removeFromSuperview];
    NSInteger count = MIN(self.forecastSlots > 0 ? self.forecastSlots : kDefaultForecastRows, (NSInteger)forecast.count);
    self.forecastHeightConstraint.constant = self.horizontalForecast ? kForecastStripHeight : kForecastRowHeight * MAX(1, count);
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = self.horizontalForecast ? UILayoutConstraintAxisHorizontal : UILayoutConstraintAxisVertical;
    stack.distribution = UIStackViewDistributionFillEqually;
    stack.spacing = 3;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.forecastContainer addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:self.forecastContainer.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:self.forecastContainer.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:self.forecastContainer.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:self.forecastContainer.bottomAnchor]
    ]];
    if (count == 0) {
        [stack addArrangedSubview:[self forecastLabel:HALocalizedString(@"cell.weather.forecast_unavailable", @"Forecast unavailable") font:[UIFont systemFontOfSize:12] color:[HATheme secondaryTextColor]]];
        return;
    }

    BOOL hourly = [self.forecastType isEqualToString:@"hourly"];
    BOOL twiceDaily = [self.forecastType isEqualToString:@"twice_daily"];
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:[HAStrings activeLanguageCode]];
    formatter.timeZone = self.forecastTimeZone ?: (hourly ? [NSTimeZone localTimeZone] : [NSTimeZone timeZoneForSecondsFromGMT:0]);
    formatter.dateFormat = hourly ? @"HH:mm" : (twiceDaily ? @"EEE HH:mm" : @"EEE");
    NSString *unit = entity.weatherTemperatureUnit ?: @"°";
    CGFloat fontSize = self.horizontalForecast ? self.forecastFontSize : 11;
    UIFont *font = [UIFont systemFontOfSize:fontSize];
    UIFont *tempFont = [UIFont monospacedDigitSystemFontOfSize:fontSize weight:UIFontWeightMedium];
    CGFloat iconSize = self.horizontalForecast ? self.forecastIconSize : 16;

    for (NSInteger i = 0; i < count; i++) {
        NSDictionary *day = forecast[i];
        if (![day isKindOfClass:[NSDictionary class]]) continue;
        NSDate *date = [day[@"datetime"] isKindOfClass:[NSString class]] ? [HADateUtils dateFromISO8601String:day[@"datetime"]] : nil;
        NSString *title = date ? [formatter stringFromDate:date] : @"—";
        NSString *condition = [day[@"condition"] isKindOfClass:[NSString class]] ? day[@"condition"] : nil;
        NSString *glyph = [HAIconMapper glyphForIconName:[HAWeatherHelper mdiIconNameForCondition:condition]];
        NSString *high = HAWeatherTemperature(day[@"temperature"], unit, self.roundTemperature);
        NSString *low = !hourly && [day[@"templow"] isKindOfClass:[NSNumber class]] ? HAWeatherTemperature(day[@"templow"], unit, self.roundTemperature) : nil;
        NSString *temperatures = low ? [NSString stringWithFormat:@"%@ / %@", high, low] : high;
        UIStackView *slot = [[UIStackView alloc] init];
        slot.axis = self.horizontalForecast ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
        slot.distribution = UIStackViewDistributionFillEqually;
        slot.spacing = 2;
        [slot addArrangedSubview:[self forecastLabel:title font:font color:[HATheme secondaryTextColor]]];
        [slot addArrangedSubview:[self forecastLabel:glyph ?: @"—" font:glyph ? [HAIconMapper mdiFontOfSize:iconSize] : font color:[HATheme primaryTextColor]]];
        [slot addArrangedSubview:[self forecastLabel:temperatures font:tempFont color:[HATheme primaryTextColor]]];
        [stack addArrangedSubview:slot];
    }
}

#pragma mark - Reuse

- (void)prepareForReuse {
    [super prepareForReuse];
    self.conditionSymbol.text = nil;
    self.conditionSymbol.hidden = NO;
    self.tempLabel.text = nil;
    self.tempLabel.hidden = NO;
    self.detailsLabel.text = nil;
    self.detailsLabel.hidden = NO;
    self.nameLabel.hidden = NO;
    self.forecastTopWhenCurrentShown.active = YES;
    self.forecastTopWhenCurrentHidden.active = NO;
    self.forecastSectionEnabled = NO;
    self.forecastType = nil;
    self.secondaryInfoAttribute = nil;
    self.forecastRequestKey = nil;
    self.forecastRequestDate = nil;
    self.cachedForecast = nil;
    self.forecastInFlight = NO;
    for (UIView *v in self.forecastContainer.subviews) [v removeFromSuperview];
}

- (void)resetThemeColors {
    [super resetThemeColors];
    self.tempLabel.textColor = [HATheme primaryTextColor];
    self.detailsLabel.textColor = [HATheme secondaryTextColor];
}

@end
