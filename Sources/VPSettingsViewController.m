#import "VPSettingsViewController.h"
#import "VPTheme.h"
#import "VPLibrary.h"
#import "VPLog.h"

@interface VPSettingsViewController ()
@property (nonatomic, copy) NSString *storageText;
@end

@implementation VPSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    VPLogSetContext(@"设置");
    self.title = @"设置";
    self.view.backgroundColor = [VPTheme background];
    self.tableView.backgroundColor = [VPTheme background];
    self.tableView.separatorColor = [VPTheme separator];
    self.tableView.rowHeight = 48;
    self.tableView.indicatorStyle = UIScrollViewIndicatorStyleWhite;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(0, 0, 44, 44);
    [close setTitle:@"完成" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    [close addTarget:self action:@selector(doneTapped) forControlEvents:UIControlEventTouchUpInside];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:close];

    [self loadStorageText];
}

- (void)doneTapped {
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

#pragma mark - 默认值

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case 0: return 1;
        default: return 2;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case 0: return @"存储";
        default: return @"关于";
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    switch (section) {
        case 0:
            return @"视频和图片保存在「文件 › 我的 iPhone › 视频播放器 › Videos / Images」里，卸载 App 会一起删掉。";
        default:
            return nil;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.backgroundColor = [VPTheme card];
    cell.textLabel.textColor = [UIColor whiteColor];
    cell.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightRegular];
    cell.detailTextLabel.textColor = [VPTheme secondaryLabel];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    if (indexPath.section == 0) {
        cell.textLabel.text = @"媒体占用";
        cell.detailTextLabel.text = self.storageText ?: @"统计中…";
    } else {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"版本";
            cell.detailTextLabel.text = [self versionText];
        } else {
            cell.textLabel.text = @"播放引擎";
            cell.detailTextLabel.text = @"MobileVLCKit 3.3.16.3";
        }
    }
    return cell;
}

#pragma mark - 信息

- (NSString *)versionText {
    NSDictionary *info = [NSBundle mainBundle].infoDictionary;
    NSString *version = info[@"CFBundleShortVersionString"] ?: @"1.0.0";
    NSString *build = info[@"CFBundleVersion"] ?: @"1";
    return [NSString stringWithFormat:@"%@ (%@)", version, build];
}

- (void)loadStorageText {
    self.storageText = @"统计中…";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        unsigned long long total = 0;
        NSFileManager *fm = [NSFileManager defaultManager];
        NSMutableArray<NSURL *> *files = [NSMutableArray array];
        for (NSURL *folder in @[[VPLibrary shared].folderURL, [VPLibrary shared].imageFolderURL]) {
            NSArray<NSURL *> *found = [fm contentsOfDirectoryAtURL:folder
                                       includingPropertiesForKeys:@[NSURLFileSizeKey]
                                                          options:NSDirectoryEnumerationSkipsHiddenFiles
                                                            error:NULL];
            if (found) { [files addObjectsFromArray:found]; }
        }
        for (NSURL *url in files) {
            NSNumber *size = nil;
            [url getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
            total += size.unsignedLongLongValue;
        }
        NSString *text = [NSString stringWithFormat:@"%llu 个项目 · %@", (unsigned long long)files.count, VPFileSize((long long)total)];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.storageText = text;
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
        });
    });
}

@end
