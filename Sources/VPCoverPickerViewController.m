#import "VPCoverPickerViewController.h"
#import "VPAlbum.h"
#import "VPAlbumStore.h"
#import "VPLibrary.h"
#import "VPMediaGridCell.h"
#import "VPTheme.h"

@interface VPCoverPickerViewController () <UICollectionViewDataSource, UICollectionViewDelegate>
@property (nonatomic, strong) VPAlbum *album;
@property (nonatomic, strong) NSArray<VPVideoItem *> *items;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UIView *previewBar;
@property (nonatomic, strong) UIImageView *previewView;
@property (nonatomic, strong) UILabel *previewLabel;
@property (nonatomic, strong) UISlider *timeSlider;
@property (nonatomic, strong) UIButton *confirmButton;
@property (nonatomic, strong, nullable) VPVideoItem *selectedItem;
@property (nonatomic, strong, nullable) UIImage *selectedImage;
@property (nonatomic) double selectedTime;
@property (nonatomic) NSInteger frameRequestToken;
@end

@implementation VPCoverPickerViewController

- (instancetype)initWithAlbum:(VPAlbum *)album items:(NSArray<VPVideoItem *> *)items {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _album = album;
        _items = [items copy];
        _selectedTime = -1;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"选择封面";
    self.view.backgroundColor = [VPTheme background];
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:@"取消" style:UIBarButtonItemStylePlain
               target:self action:@selector(cancelTapped)];
    if (self.album.coverKey) {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
            initWithTitle:@"恢复自动" style:UIBarButtonItemStylePlain
                   target:self action:@selector(resetTapped)];
    }
    [self buildPreviewBar];
    [self buildCollectionView];
}

- (void)buildPreviewBar {
    self.previewBar = [[UIView alloc] init];
    self.previewBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.previewBar.backgroundColor = [VPTheme card];
    [self.view addSubview:self.previewBar];

    self.previewView = [[UIImageView alloc] init];
    self.previewView.translatesAutoresizingMaskIntoConstraints = NO;
    self.previewView.contentMode = UIViewContentModeScaleAspectFill;
    self.previewView.clipsToBounds = YES;
    self.previewView.layer.cornerRadius = 8;
    self.previewView.backgroundColor = [VPTheme cardRaised];
    [self.previewBar addSubview:self.previewView];

    self.previewLabel = [[UILabel alloc] init];
    self.previewLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.previewLabel.text = @"点下面任意一个视频或图片";
    self.previewLabel.font = [UIFont systemFontOfSize:13];
    self.previewLabel.textColor = [UIColor secondaryLabelColor];
    [self.previewBar addSubview:self.previewLabel];

    self.timeSlider = [[UISlider alloc] init];
    self.timeSlider.translatesAutoresizingMaskIntoConstraints = NO;
    self.timeSlider.minimumValue = 0;
    self.timeSlider.maximumValue = 1;
    self.timeSlider.hidden = YES;
    [self.timeSlider addTarget:self action:@selector(sliderChanged:)
              forControlEvents:UIControlEventValueChanged];
    [self.timeSlider addTarget:self action:@selector(sliderEnded:)
              forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    [self.previewBar addSubview:self.timeSlider];

    self.confirmButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.confirmButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.confirmButton setTitle:@"使用此封面" forState:UIControlStateNormal];
    self.confirmButton.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    self.confirmButton.enabled = NO;
    [self.confirmButton addTarget:self action:@selector(confirmTapped)
                 forControlEvents:UIControlEventTouchUpInside];
    [self.previewBar addSubview:self.confirmButton];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.previewBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.previewBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.previewBar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.previewBar.topAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-132],

        [self.previewView.leadingAnchor constraintEqualToAnchor:self.previewBar.leadingAnchor constant:16],
        [self.previewView.topAnchor constraintEqualToAnchor:self.previewBar.topAnchor constant:12],
        [self.previewView.widthAnchor constraintEqualToConstant:72],
        [self.previewView.heightAnchor constraintEqualToConstant:72],

        [self.previewLabel.leadingAnchor constraintEqualToAnchor:self.previewView.trailingAnchor constant:12],
        [self.previewLabel.topAnchor constraintEqualToAnchor:self.previewBar.topAnchor constant:12],
        [self.previewLabel.trailingAnchor constraintEqualToAnchor:self.previewBar.trailingAnchor constant:-16],

        [self.timeSlider.leadingAnchor constraintEqualToAnchor:self.previewView.trailingAnchor constant:12],
        [self.timeSlider.trailingAnchor constraintEqualToAnchor:self.previewBar.trailingAnchor constant:-16],
        [self.timeSlider.topAnchor constraintEqualToAnchor:self.previewLabel.bottomAnchor constant:4],

        [self.confirmButton.leadingAnchor constraintEqualToAnchor:self.previewView.trailingAnchor constant:12],
        [self.confirmButton.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8],
        [self.confirmButton.heightAnchor constraintEqualToConstant:44],
    ]];
}

- (void)buildCollectionView {
    UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
    layout.minimumInteritemSpacing = 8;
    layout.minimumLineSpacing = 8;
    layout.sectionInset = UIEdgeInsetsMake(8, 16, 24, 16);
    self.collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero
                                             collectionViewLayout:layout];
    self.collectionView.translatesAutoresizingMaskIntoConstraints = NO;
    self.collectionView.backgroundColor = [VPTheme background];
    self.collectionView.dataSource = self;
    self.collectionView.delegate = self;
    [self.collectionView registerClass:[VPMediaGridCell class]
            forCellWithReuseIdentifier:@"media"];
    [self.view addSubview:self.collectionView];
    [NSLayoutConstraint activateConstraints:@[
        [self.collectionView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.collectionView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.collectionView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.collectionView.bottomAnchor constraintEqualToAnchor:self.previewBar.topAnchor],
    ]];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    CGFloat width = self.collectionView.bounds.size.width;
    if (width <= 0) { return; }
    CGFloat side = floor((width - 32 - 16) / 3.0);
    UICollectionViewFlowLayout *layout = (UICollectionViewFlowLayout *)self.collectionView.collectionViewLayout;
    if (fabs(layout.itemSize.width - side) > 0.5) {
        layout.itemSize = CGSizeMake(side, side);
        [layout invalidateLayout];
    }
}

#pragma mark - 列表

- (NSInteger)collectionView:(UICollectionView *)collectionView
     numberOfItemsInSection:(NSInteger)section {
    return self.items.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView
                  cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    VPMediaGridCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"media"
                                                                      forIndexPath:indexPath];
    [cell configureWithItem:self.items[indexPath.item]];
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView
didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    [collectionView deselectItemAtIndexPath:indexPath animated:YES];
    if (indexPath.item >= (NSInteger)self.items.count) { return; }
    VPVideoItem *item = self.items[indexPath.item];
    self.selectedItem = item;
    self.selectedImage = nil;
    self.confirmButton.enabled = NO;
    if (item.isImage) {
        self.selectedTime = -1;
        self.timeSlider.hidden = YES;
        self.previewLabel.text = item.name;
        [self loadFrameAtTime:0];
    } else {
        double duration = MAX(item.duration, 0);
        self.selectedTime = duration > 0 ? MIN(3.0, MAX(0.2, duration * 0.1)) : 0;
        self.timeSlider.hidden = duration <= 0;
        self.timeSlider.maximumValue = (float)MAX(duration, 1);
        self.timeSlider.value = (float)self.selectedTime;
        self.previewLabel.text = [NSString stringWithFormat:@"%@ · %@",
                                  item.name, VPClock(self.selectedTime)];
        [self loadFrameAtTime:self.selectedTime];
    }
}

#pragma mark - 选帧

- (void)sliderChanged:(UISlider *)slider {
    self.selectedTime = slider.value;
    // 拖动中图还是旧帧，禁止确认，松手取到新帧才启用，避免图和时间对不上。
    self.confirmButton.enabled = NO;
    if (self.selectedItem) {
        self.previewLabel.text = [NSString stringWithFormat:@"%@ · %@",
                                  self.selectedItem.name, VPClock(self.selectedTime)];
    }
}

- (void)sliderEnded:(UISlider *)slider {
    self.selectedTime = slider.value;
    [self loadFrameAtTime:self.selectedTime];
}

- (void)loadFrameAtTime:(double)seconds {
    VPVideoItem *item = self.selectedItem;
    if (!item) { return; }
    NSInteger token = ++self.frameRequestToken;
    __weak typeof(self) weakSelf = self;
    [[VPLibrary shared] frameImageForItem:item atTime:seconds completion:^(UIImage *image) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || token != self.frameRequestToken || self.selectedItem != item) { return; }
        if (!image) {
            self.previewLabel.text = @"这一帧取不到，换个位置试试";
            self.confirmButton.enabled = NO;
            return;
        }
        self.selectedImage = image;
        self.previewView.image = image;
        self.confirmButton.enabled = YES;
    }];
}

#pragma mark - 动作

- (void)cancelTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)resetTapped {
    NSString *errorText = nil;
    BOOL ok = [[VPAlbumStore shared] setCoverKey:nil coverTime:-1
                                      forAlbumID:self.album.albumID errorText:&errorText];
    if (ok) {
        [[VPLibrary shared] removeCoverImageForAlbumID:self.album.albumID];
        [self dismissViewControllerAnimated:YES completion:nil];
    } else {
        [self showError:errorText ?: @"请稍后再试。"];
    }
}

- (void)confirmTapped {
    VPVideoItem *item = self.selectedItem;
    UIImage *image = self.selectedImage;
    if (!item || !image) { return; }
    // 先同步写封面图，再 setCoverKey 发通知刷新首页，顺序反了首页会读到旧图。
    [[VPLibrary shared] saveCoverImage:image forAlbumID:self.album.albumID];
    NSString *errorText = nil;
    BOOL ok = [[VPAlbumStore shared] setCoverKey:item.url.lastPathComponent
                                       coverTime:self.selectedTime
                                      forAlbumID:self.album.albumID
                                       errorText:&errorText];
    if (!ok) {
        [self showError:errorText ?: @"请稍后再试。"];
        return;
    }
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)showError:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"没法设置封面"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了"
                                              style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
