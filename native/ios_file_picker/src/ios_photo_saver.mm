#include "ios_photo_saver.h"

#include <godot_cpp/core/class_db.hpp>

#import <UIKit/UIKit.h>

using namespace godot;

/// 保存が終わるまで IOSPhotoSaver を手放さずに待つ
@interface SusuruSimPhotoDelegate : NSObject {
@public
	Ref<IOSPhotoSaver> owner;
}
@end

@implementation SusuruSimPhotoDelegate

- (void)video:(NSString *)path didFinishSavingWithError:(NSError *)error contextInfo:(void *)info {
	[self image:nil didFinishSavingWithError:error contextInfo:info];
}

- (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)info {
	if (error) {
		NSLog(@"SusuruSim: photo save failed: %@", error);
	}
	BOOL ok = error == nil;
	// 別のスレッドで呼ばれることがあるので、ゲームのスレッドに戻してから手放す
	dispatch_async(dispatch_get_main_queue(), ^{
		SusuruSimPhotoDelegate *d = (__bridge_transfer SusuruSimPhotoDelegate *)info;
		d->owner->notify_saved(ok);
		d->owner.unref();
	});
}

@end

void IOSPhotoSaver::_bind_methods() {
	ClassDB::bind_method(D_METHOD("save", "path"), &IOSPhotoSaver::save);
	ADD_SIGNAL(MethodInfo("saved", PropertyInfo(Variant::BOOL, "ok")));
}

bool IOSPhotoSaver::save(const String &p_path) {
	// 説明が無いまま写真に触ると、iOS がアプリを落とす
	if ([NSBundle.mainBundle objectForInfoDictionaryKey:@"NSPhotoLibraryAddUsageDescription"] == nil) {
		return false;
	}
	NSString *path = [NSString stringWithUTF8String:p_path.utf8().get_data()];
	const bool video = [path.pathExtension isEqualToString:@"mp4"];
	UIImage *image = video ? nil : [UIImage imageWithContentsOfFile:path];
	if (video ? !UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(path) : image == nil) {
		return false;
	}
	SusuruSimPhotoDelegate *d = [SusuruSimPhotoDelegate new];
	d->owner = Ref<IOSPhotoSaver>(this);
	if (video) {
		UISaveVideoAtPathToSavedPhotosAlbum(path, d, @selector(video:didFinishSavingWithError:contextInfo:),
				(__bridge_retained void *)d);
		return true;
	}
	UIImageWriteToSavedPhotosAlbum(image, d, @selector(image:didFinishSavingWithError:contextInfo:),
			(__bridge_retained void *)d);
	return true;
}

void IOSPhotoSaver::notify_saved(bool p_ok) {
	call_deferred("emit_signal", "saved", p_ok);
}
