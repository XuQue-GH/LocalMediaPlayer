#import <UIKit/UIKit.h>

@class VPAlbum;
@class VPVideoItem;

NS_ASSUME_NONNULL_BEGIN

/// 选相册封面：从相册内的视频/图片里选一个，视频可拖滑杆选某一帧。
@interface VPCoverPickerViewController : UIViewController

- (instancetype)initWithAlbum:(VPAlbum *)album items:(NSArray<VPVideoItem *> *)items;

@end

NS_ASSUME_NONNULL_END
