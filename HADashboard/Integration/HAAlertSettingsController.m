#import "HAAlertCenter.h"
#import "HAStrings.h"
#import "HATheme.h"

@interface HAAlertSettingsController () <UIDocumentPickerDelegate>
@property (nonatomic, copy) NSString *importSeverity;
@end

@implementation HAAlertSettingsController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = HALocalizedString(@"panel.settings.title", @"Managed notification settings");
    self.tableView.backgroundColor = [HATheme backgroundColor];
    self.tableView.separatorColor = [HATheme controlBorderColor];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 62;
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; [HAAlertSounds stopPreview]; }
- (NSString *)severity:(NSInteger)section { return section == 2 ? @"critical" : @"important"; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 4; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    if (section == 3) return MAX(1, (NSInteger)[HAAlertCenter sharedCenter].history.count);
    return 4;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return HALocalizedString(@"panel.alert.normal", @"Ordinary alert");
    if (section == 1) return HALocalizedString(@"panel.alert.important", @"Important alert");
    if (section == 2) return HALocalizedString(@"panel.alert.critical", @"Critical alert");
    return HALocalizedString(@"panel.settings.history", @"History");
}
- (NSString *)toneLabel:(NSString *)tone {
    if ([tone isEqual:@"alarm"]) return HALocalizedString(@"panel.sound.alarm", @"Alarm tone");
    if ([tone isEqual:@"custom"]) return HALocalizedString(@"panel.sound.custom", @"Imported audio");
    return HALocalizedString(@"panel.sound.chime", @"Soft chime");
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.backgroundColor = [HATheme controlBackgroundColor];
    cell.textLabel.textColor = [HATheme primaryTextColor]; cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.textColor = [HATheme secondaryTextColor]; cell.detailTextLabel.numberOfLines = 0;
    cell.tintColor = [HATheme accentColor];
    if (indexPath.section == 0) {
        cell.textLabel.text = HALocalizedString(@"panel.sound.system", @"Standard iOS notification sound");
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == 3) {
        NSArray *history = [HAAlertCenter sharedCenter].history;
        if (indexPath.row >= (NSInteger)history.count) cell.textLabel.text = HALocalizedString(@"panel.history.empty", @"No managed notifications");
        else {
            NSDictionary *item = history[indexPath.row];
            cell.textLabel.text = [item[@"title"] length] ? item[@"title"] : item[@"message"];
            NSDateFormatter *formatter = [[NSDateFormatter alloc] init]; formatter.dateFormat = @"dd.MM.yyyy HH:mm";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@", item[@"message"], [formatter stringFromDate:item[@"created"]]];
        }
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        NSString *severity = [self severity:indexPath.section];
        switch (indexPath.row) {
            case 0:
                cell.textLabel.text = HALocalizedString(@"panel.sound.select", @"Select sound");
                cell.detailTextLabel.text = [self toneLabel:[HAAlertSounds toneForSeverity:severity]];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator; break;
            case 1:
                cell.textLabel.text = HALocalizedString(@"panel.sound.volume", @"Sound volume");
                {
                    UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0,0,145,36)];
                    slider.minimumValue = 0; slider.maximumValue = 1; slider.value = [HAAlertSounds volumeForSeverity:severity];
                    slider.tag = indexPath.section;
                    slider.accessibilityLabel = cell.textLabel.text;
                    [slider addTarget:self action:@selector(volumeChanged:) forControlEvents:UIControlEventValueChanged];
                    cell.accessoryView = slider; cell.selectionStyle = UITableViewCellSelectionStyleNone;
                } break;
            case 2:
                cell.textLabel.text = HALocalizedString(@"panel.sound.preview", @"Preview sound"); break;
            case 3:
                cell.textLabel.text = HALocalizedString(@"panel.sound.import", @"Import MP3, WAV or M4A");
                cell.detailTextLabel.text = HALocalizedString(@"panel.sound.limit", @"Local audio limit"); break;
        }
    }
    return cell;
}
- (void)volumeChanged:(UISlider *)slider { [HAAlertSounds setVolume:slider.value severity:[self severity:slider.tag]]; }
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section < 1 || indexPath.section > 2) return;
    NSString *severity = [self severity:indexPath.section];
    if (indexPath.row == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:HALocalizedString(@"panel.sound.select", @"Select sound") message:nil preferredStyle:UIAlertControllerStyleAlert];
        for (NSString *tone in @[@"chime", @"alarm", @"custom"]) {
            if ([tone isEqual:@"custom"] && ![HAAlertSounds hasCustomSound:severity]) continue;
            [alert addAction:[UIAlertAction actionWithTitle:[self toneLabel:tone] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                [HAAlertSounds setTone:tone severity:severity]; [self.tableView reloadData];
            }]];
        }
        [alert addAction:[UIAlertAction actionWithTitle:HALocalizedString(@"action.cancel", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    } else if (indexPath.row == 2) [HAAlertSounds previewSeverity:severity];
    else if (indexPath.row == 3) {
        self.importSeverity = severity;
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.audio"] inMode:UIDocumentPickerModeImport];
        picker.delegate = self; [self presentViewController:picker animated:YES completion:nil];
    }
}
- (void)handleImport:(NSURL *)url {
    if (![HAAlertSounds importFile:url severity:self.importSeverity]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:HALocalizedString(@"panel.sound.import_error", @"Invalid audio file") message:HALocalizedString(@"panel.sound.limit", @"Local audio limit") preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:HALocalizedString(@"action.ok", @"OK") style:UIAlertActionStyleDefault handler:nil]];
        dispatch_async(dispatch_get_main_queue(), ^{ [self presentViewController:alert animated:YES completion:nil]; });
    }
    [self.tableView reloadData];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url { [self handleImport:url]; }
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls API_AVAILABLE(ios(11.0)) { if (urls.count) [self handleImport:urls.firstObject]; }
@end
